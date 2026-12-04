package com.guangji.photoguide.camera

import android.content.Context
import android.graphics.BitmapFactory
import android.util.Size
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import java.io.File
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * CameraX 会话。一个实例只允许一个 live 会话。
 *
 * 第一版覆盖手册第 1、2 周的基线：预览、拍照、对焦、曝光、变焦、闪光、
 * 最新帧分析。场景模型、GPU 滤镜和自动抓拍在后续周接入。
 */
class CameraController(
    private val context: Context,
    private val lifecycleOwner: LifecycleOwner,
    private val onFrame: (Map<String, Any?>) -> Unit,
) {
    private val mainExecutor = ContextCompat.getMainExecutor(context)
    private val captureStore = CaptureStore(context)
    private val captureInFlight = AtomicBoolean(false)
    private val completedCaptures = mutableMapOf<String, String>()

    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var imageCapture: ImageCapture? = null
    private var imageAnalysis: ImageAnalysis? = null
    private var analysisExecutor: ExecutorService? = null
    private var previewView: PreviewView? = null
    private var sessionId: String? = null

    fun attachPreview(view: PreviewView?) {
        previewView = view
    }

    fun start(
        config: CameraStartConfig,
        callback: (Result<CameraCapabilities>) -> Unit,
    ) {
        if (sessionId != null) {
            callback(Result.failure(IllegalStateException("SESSION_ACTIVE")))
            return
        }
        val view = previewView
        if (view == null) {
            callback(Result.failure(IllegalStateException("PREVIEW_NOT_READY")))
            return
        }

        val future = ProcessCameraProvider.getInstance(context)
        future.addListener(
            {
                try {
                    val cameraProvider = future.get()
                    provider = cameraProvider
                    val selector = if (config.lens == "front") {
                        CameraSelector.DEFAULT_FRONT_CAMERA
                    } else {
                        CameraSelector.DEFAULT_BACK_CAMERA
                    }
                    if (!cameraProvider.hasCamera(selector)) {
                        throw IllegalStateException("CAMERA_NOT_AVAILABLE")
                    }

                    val preview = Preview.Builder().build().also {
                        it.setSurfaceProvider(view.surfaceProvider)
                    }
                    val capture = ImageCapture.Builder()
                        .setCaptureMode(ImageCapture.CAPTURE_MODE_MINIMIZE_LATENCY)
                        .setTargetRotation(config.targetRotation)
                        .build()
                    val analysis = ImageAnalysis.Builder()
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .setTargetResolution(
                            Size(
                                config.analysisWidth.coerceAtLeast(320),
                                config.analysisHeight.coerceAtLeast(240),
                            ),
                        )
                        .build()

                    val executor = Executors.newSingleThreadExecutor()
                    analysisExecutor = executor
                    analysis.setAnalyzer(executor, FrameAnalyzer { event -> onFrame(event) })

                    cameraProvider.unbindAll()
                    camera = cameraProvider.bindToLifecycle(
                        lifecycleOwner,
                        selector,
                        preview,
                        capture,
                        analysis,
                    )
                    imageCapture = capture
                    imageAnalysis = analysis
                    sessionId = UUID.randomUUID().toString()
                    callback(Result.success(capabilities(camera!!, capture)))
                } catch (exception: Exception) {
                    stopInternal()
                    callback(Result.failure(exception))
                }
            },
            mainExecutor,
        )
    }

    fun stop() {
        stopInternal()
    }

    fun capture(
        requestId: String,
        callback: (Result<Map<String, Any>>) -> Unit,
    ) {
        val activeSession = sessionId
        if (activeSession == null) {
            callback(Result.failure(IllegalStateException("NO_SESSION")))
            return
        }
        if (requestId.isBlank()) {
            callback(Result.failure(IllegalArgumentException("EMPTY_REQUEST_ID")))
            return
        }
        completedCaptures[requestId]?.let { path ->
            callback(
                Result.success(
                    mapOf(
                        "requestId" to requestId,
                        "sessionId" to activeSession,
                        "path" to path,
                        "reused" to true,
                    ),
                ),
            )
            return
        }

        val capture = imageCapture
        if (capture == null) {
            callback(Result.failure(IllegalStateException("CAPTURE_NOT_READY")))
            return
        }
        if (!captureInFlight.compareAndSet(false, true)) {
            callback(Result.failure(IllegalStateException("CAPTURE_BUSY")))
            return
        }

        val temp = captureStore.newTempFile(requestId)
        val options = ImageCapture.OutputFileOptions.Builder(temp).build()
        capture.takePicture(
            options,
            mainExecutor,
            object : ImageCapture.OnImageSavedCallback {
                override fun onImageSaved(output: ImageCapture.OutputFileResults) {
                    if (sessionId != activeSession) {
                        captureStore.discard(temp)
                        captureInFlight.set(false)
                        callback(Result.failure(IllegalStateException("SESSION_CHANGED")))
                        return
                    }
                    val finalFile = captureStore.commit(temp, requestId)
                    val size = readSize(finalFile)
                    completedCaptures[requestId] = finalFile.absolutePath
                    captureInFlight.set(false)
                    callback(
                        Result.success(
                            mapOf(
                                "requestId" to requestId,
                                "sessionId" to activeSession,
                                "path" to finalFile.absolutePath,
                                "width" to size.first,
                                "height" to size.second,
                                "reused" to false,
                            ),
                        ),
                    )
                }

                override fun onError(exception: ImageCaptureException) {
                    captureStore.discard(temp)
                    captureInFlight.set(false)
                    callback(Result.failure(exception))
                }
            },
        )
    }

    fun setControls(
        args: Map<*, *>,
        callback: (Result<Unit>) -> Unit,
    ) {
        val activeCamera = camera
        if (activeCamera == null) {
            callback(Result.failure(IllegalStateException("NO_SESSION")))
            return
        }
        try {
            val control = activeCamera.cameraControl
            val info = activeCamera.cameraInfo
            val zoomState = info.zoomState.value

            (args["zoom"] as? Number)?.toFloat()?.let { requested ->
                val min = zoomState?.minZoomRatio ?: 1f
                val max = zoomState?.maxZoomRatio ?: 1f
                control.setZoomRatio(requested.coerceIn(min, max))
            }
            (args["exposure"] as? Number)?.toInt()?.let { requested ->
                val range = info.exposureState.exposureCompensationRange
                control.setExposureCompensationIndex(
                    requested.coerceIn(range.lower, range.upper),
                )
            }
            (args["flash"] as? String)?.let { flash ->
                imageCapture?.flashMode = when (flash.lowercase()) {
                    "on" -> ImageCapture.FLASH_MODE_ON
                    "auto" -> ImageCapture.FLASH_MODE_AUTO
                    else -> ImageCapture.FLASH_MODE_OFF
                }
            }

            val focusX = (args["focusX"] as? Number)?.toFloat()
            val focusY = (args["focusY"] as? Number)?.toFloat()
            if (focusX != null && focusY != null) {
                val view = previewView
                if (view == null) {
                    callback(Result.failure(IllegalStateException("PREVIEW_NOT_READY")))
                    return
                }
                val width = view.width.coerceAtLeast(1)
                val height = view.height.coerceAtLeast(1)
                val point = view.meteringPointFactory.createPoint(
                    focusX.coerceIn(0f, 1f) * width,
                    focusY.coerceIn(0f, 1f) * height,
                )
                val action = FocusMeteringAction.Builder(
                    point,
                    FocusMeteringAction.FLAG_AF or FocusMeteringAction.FLAG_AE,
                ).setAutoCancelDuration(3, TimeUnit.SECONDS).build()
                control.startFocusAndMetering(action).addListener(
                    { callback(Result.success(Unit)) },
                    mainExecutor,
                )
            } else {
                callback(Result.success(Unit))
            }
        } catch (exception: Exception) {
            callback(Result.failure(exception))
        }
    }

    fun dispose() {
        stopInternal()
        previewView = null
    }

    private fun stopInternal() {
        provider?.unbindAll()
        imageAnalysis?.clearAnalyzer()
        analysisExecutor?.shutdown()
        analysisExecutor = null
        imageCapture = null
        imageAnalysis = null
        camera = null
        sessionId = null
        captureInFlight.set(false)
        completedCaptures.clear()
    }

    private fun capabilities(
        camera: Camera,
        capture: ImageCapture,
    ): CameraCapabilities {
        val info = camera.cameraInfo
        val zoomState = info.zoomState.value
        val exposureRange = info.exposureState.exposureCompensationRange
        val captureSize = capture.resolutionInfo?.resolution
        return CameraCapabilities(
            sessionId = sessionId ?: "",
            hasFlash = info.hasFlashUnit(),
            minZoom = zoomState?.minZoomRatio ?: 1f,
            maxZoom = zoomState?.maxZoomRatio ?: 1f,
            exposureMin = exposureRange.lower,
            exposureMax = exposureRange.upper,
            previewWidth = previewView?.width ?: 0,
            previewHeight = previewView?.height ?: 0,
            captureWidth = captureSize?.width ?: 0,
            captureHeight = captureSize?.height ?: 0,
        )
    }

    private fun readSize(file: File): Pair<Int, Int> {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, options)
        return options.outWidth to options.outHeight
    }
}
