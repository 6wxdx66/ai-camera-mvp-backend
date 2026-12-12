package com.guangji.photoguide.camera

import android.content.Context
import android.graphics.BitmapFactory
import android.view.Surface
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.FocusMeteringAction
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageCapture
import androidx.camera.core.ImageCaptureException
import androidx.camera.core.Preview
import androidx.camera.core.UseCaseGroup
import androidx.camera.core.ViewPort
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.exifinterface.media.ExifInterface
import androidx.lifecycle.LifecycleOwner
import com.guangji.photoguide.vision.FaceSubjectDetector
import android.util.Rational
import java.io.File
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

/**
 * CameraX 会话。一个实例只允许一个 live 会话。
 *
 * 支持 4:3 / 1:1 / 16:9，并通过共享 ViewPort 让 Preview、ImageCapture、
 * ImageAnalysis 使用同一套裁切与旋转。capture 返回 JPEG、EXIF、预览坐标和
 * JPEG -> 预览的变换矩阵，供 W02.3 的 12 组真机校准使用。
 */
class CameraController(
    private val context: Context,
    private val lifecycleOwner: LifecycleOwner,
    private val onFrame: (Map<String, Any?>) -> Unit,
) {
    private val mainExecutor = ContextCompat.getMainExecutor(context)
    private val captureStore = CaptureStore(context)
    private val captureInFlight = AtomicBoolean(false)
    private val completedCaptures = mutableMapOf<String, Map<String, Any>>()

    private var provider: ProcessCameraProvider? = null
    private var camera: Camera? = null
    private var imageCapture: ImageCapture? = null
    private var imageAnalysis: ImageAnalysis? = null
    private var analysisExecutor: ExecutorService? = null
    private var previewView: PreviewView? = null
    private var subjectDetector: FaceSubjectDetector? = null
    private var sessionId: String? = null
    private var currentConfig = CameraStartConfig()
    private var resolvedRotation: Int = Surface.ROTATION_0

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

        val rotation = resolveRotation(config, view)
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
                        .setTargetRotation(rotation)
                        .build()
                    val analysis = ImageAnalysis.Builder()
                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                        .setTargetRotation(rotation)
                        .build()

                    val executor = Executors.newSingleThreadExecutor()
                    analysisExecutor = executor
                    val detector = try {
                        FaceSubjectDetector()
                    } catch (_: Exception) {
                        null
                    }
                    subjectDetector = detector
                    analysis.setAnalyzer(
                        executor,
                        FrameAnalyzer(
                            detector = detector,
                            mirrorHorizontally = config.lens == "front",
                        ) { event -> onFrame(event) },
                    )

                    val viewPort = ViewPort.Builder(
                        aspectRatioRational(config.aspectRatio),
                        rotation,
                    ).build()
                    val useCaseGroup = UseCaseGroup.Builder()
                        .addUseCase(preview)
                        .addUseCase(capture)
                        .addUseCase(analysis)
                        .setViewPort(viewPort)
                        .build()

                    cameraProvider.unbindAll()
                    camera = cameraProvider.bindToLifecycle(
                        lifecycleOwner,
                        selector,
                        useCaseGroup,
                    )
                    imageCapture = capture
                    imageAnalysis = analysis
                    currentConfig = config
                    resolvedRotation = rotation
                    sessionId = UUID.randomUUID().toString()
                    callback(Result.success(capabilities(camera!!, capture, config)))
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
        completedCaptures[requestId]?.let { payload ->
            callback(
                Result.success(
                    payload + mapOf(
                        "requestId" to requestId,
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
                    val payload = captureMetadata(finalFile, activeSession)
                    completedCaptures[requestId] = payload
                    captureInFlight.set(false)
                    callback(
                        Result.success(
                            payload + mapOf(
                                "requestId" to requestId,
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
        callback: (Result<Map<String, Any?>>) -> Unit,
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
                val focusFuture = control.startFocusAndMetering(action)
                focusFuture.addListener(
                    {
                        try {
                            val focusResult = focusFuture.get()
                            callback(
                                Result.success(
                                    mapOf(
                                        "isFocusSuccessful" to focusResult.isFocusSuccessful,
                                    ),
                                ),
                            )
                        } catch (exception: Exception) {
                            callback(Result.failure(exception))
                        }
                    },
                    mainExecutor,
                )
            } else {
                callback(Result.success(mapOf("isFocusSuccessful" to null)))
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
        subjectDetector?.close()
        subjectDetector = null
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
        config: CameraStartConfig,
    ): CameraCapabilities {
        val info = camera.cameraInfo
        val zoomState = info.zoomState.value
        val exposureRange = info.exposureState.exposureCompensationRange
        val captureSize = capture.resolutionInfo?.resolution
        val view = previewView
        val viewWidth = view?.width ?: 0
        val viewHeight = view?.height ?: 0
        return CameraCapabilities(
            sessionId = sessionId ?: "",
            aspectRatio = config.aspectRatio,
            viewWidth = viewWidth,
            viewHeight = viewHeight,
            contentRect = RectData(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat()),
            cropRect = RectData(0f, 0f, 1f, 1f),
            sourceWidth = captureSize?.width ?: 0,
            sourceHeight = captureSize?.height ?: 0,
            rotationDegrees = rotationDegrees(resolvedRotation),
            previewMirrored = config.lens == "front",
            jpegMirrored = false,
            hasFlash = info.hasFlashUnit(),
            minZoom = zoomState?.minZoomRatio ?: 1f,
            maxZoom = zoomState?.maxZoomRatio ?: 1f,
            exposureMin = exposureRange.lower,
            exposureMax = exposureRange.upper,
            previewWidth = viewWidth,
            previewHeight = viewHeight,
            captureWidth = captureSize?.width ?: 0,
            captureHeight = captureSize?.height ?: 0,
        )
    }

    private fun captureMetadata(
        file: File,
        activeSession: String,
    ): Map<String, Any> {
        val raw = readSize(file)
        val exifOrientation = readExifOrientation(file)
        val oriented = if (exifOrientation == ExifInterface.ORIENTATION_ROTATE_90 ||
            exifOrientation == ExifInterface.ORIENTATION_ROTATE_270
        ) {
            raw.second to raw.first
        } else {
            raw
        }
        val view = previewView
        val viewWidth = view?.width ?: 0
        val viewHeight = view?.height ?: 0
        val content = RectData(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
        val transform = jpegToViewMatrix(
            jpegWidth = oriented.first,
            jpegHeight = oriented.second,
            viewWidth = viewWidth,
            viewHeight = viewHeight,
        )
        val inverse = invertMatrix(transform)
        val captureSize = imageCapture?.resolutionInfo?.resolution

        return mapOf(
            "sessionId" to activeSession,
            "aspectRatio" to currentConfig.aspectRatio,
            "path" to file.absolutePath,
            "width" to oriented.first,
            "height" to oriented.second,
            "jpegWidth" to raw.first,
            "jpegHeight" to raw.second,
            "jpegOrientedWidth" to oriented.first,
            "jpegOrientedHeight" to oriented.second,
            "exifOrientation" to exifOrientation,
            "rotationDegrees" to rotationDegrees(resolvedRotation),
            "previewMirrored" to (currentConfig.lens == "front"),
            "jpegMirrored" to false,
            "viewSizePx" to mapOf("width" to viewWidth, "height" to viewHeight),
            "contentRect" to content.toMap(),
            "cropRect" to RectData(0f, 0f, 1f, 1f).toMap(),
            "cropSpace" to "normalized_capture",
            "sourceWidth" to (captureSize?.width ?: raw.first),
            "sourceHeight" to (captureSize?.height ?: raw.second),
            "jpegToViewMatrix" to transform,
            "viewToJpegMatrix" to inverse,
        )
    }

    private fun readSize(file: File): Pair<Int, Int> {
        val options = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, options)
        return options.outWidth to options.outHeight
    }

    private fun readExifOrientation(file: File): Int =
        ExifInterface(file.absolutePath).getAttributeInt(
            ExifInterface.TAG_ORIENTATION,
            ExifInterface.ORIENTATION_NORMAL,
        )

    private fun resolveRotation(
        config: CameraStartConfig,
        view: PreviewView,
    ): Int {
        if (config.targetRotation >= 0) return config.targetRotation
        return view.display?.rotation ?: Surface.ROTATION_0
    }

    private fun aspectRatioRational(value: String): Rational = when (value) {
        "1:1" -> Rational(1, 1)
        "16:9" -> Rational(16, 9)
        else -> Rational(4, 3)
    }

    private fun rotationDegrees(rotation: Int): Int = when (rotation) {
        Surface.ROTATION_90 -> 90
        Surface.ROTATION_180 -> 180
        Surface.ROTATION_270 -> 270
        else -> 0
    }

    private fun jpegToViewMatrix(
        jpegWidth: Int,
        jpegHeight: Int,
        viewWidth: Int,
        viewHeight: Int,
    ): List<Float> {
        if (jpegWidth <= 0 || jpegHeight <= 0 || viewWidth <= 0 || viewHeight <= 0) {
            return listOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        }
        val scale = max(
            viewWidth.toFloat() / jpegWidth,
            viewHeight.toFloat() / jpegHeight,
        )
        val tx = (viewWidth - jpegWidth * scale) / 2f
        val ty = (viewHeight - jpegHeight * scale) / 2f
        return listOf(scale, 0f, tx, 0f, scale, ty, 0f, 0f, 1f)
    }

    private fun invertMatrix(matrix: List<Float>): List<Float> {
        if (matrix.size != 9) return listOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        val scale = matrix[0]
        if (scale == 0f) return listOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        val tx = matrix[2]
        val ty = matrix[5]
        val inverse = 1f / scale
        return listOf(
            inverse, 0f, -tx * inverse,
            0f, inverse, -ty * inverse,
            0f, 0f, 1f,
        )
    }
}
