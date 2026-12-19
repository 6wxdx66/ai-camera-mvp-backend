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
import com.guangji.photoguide.render.FilterCatalog
import com.guangji.photoguide.render.FilterPreviewEffect
import com.guangji.photoguide.render.FilterRecipe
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
    private var sessionId: String? = null
    private var startGeneration = 0
    private var currentConfig = CameraStartConfig()
    private var currentRecipe: FilterRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
    private var previewEffect: FilterPreviewEffect? = null
    private var effectsDisabled = false
    fun lastFilterRecipe(): FilterRecipe = currentRecipe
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

        if (view.width <= 0 || view.height <= 0) {
            callback(Result.failure(IllegalStateException("PREVIEW_LAYOUT_NOT_READY")))
            return
        }
        val rotation = resolveRotation(config, view)
        val generation = ++startGeneration
        val future = ProcessCameraProvider.getInstance(context)
        future.addListener(
            {
                if (generation != startGeneration || previewView !== view) {
                    callback(Result.failure(IllegalStateException("START_CANCELLED")))
                    return@addListener
                }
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

                    val preview = Preview.Builder().setTargetRotation(rotation).build().also {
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
                    analysis.setAnalyzer(executor, FrameAnalyzer { event -> onFrame(event) })

                    val viewPort = ViewPort.Builder(
                        Rational(view.width.coerceAtLeast(1), view.height.coerceAtLeast(1)),
                        rotation,
                    ).build()
                    val effect = if (effectsDisabled) null else try {
                        FilterPreviewEffect.create(context, currentRecipe) { _ ->
                            mainExecutor.execute {
                                if (generation == startGeneration && sessionId != null) {
                                    effectsDisabled = true
                                    stopInternal()
                                    currentRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
                                    start(config) { outcome ->
                                        onFrame(mapOf("filterPreviewUnavailable" to true,
                                            "cameraRecovered" to outcome.isSuccess,
                                            "capabilities" to outcome.getOrNull()?.toMap()))
                                    }
                                }
                            }
                        }
                    } catch (_: Exception) {
                        effectsDisabled = true
                        currentRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
                        null
                    }
                    previewEffect = effect
                    val group = UseCaseGroup.Builder()
                        .addUseCase(preview).addUseCase(capture).addUseCase(analysis)
                        .setViewPort(viewPort)
                    if (effect != null) group.addEffect(effect)
                    val useCaseGroup = group.build()

                    cameraProvider.unbindAll()
                    camera = try {
                        cameraProvider.bindToLifecycle(lifecycleOwner, selector, useCaseGroup)
                    } catch (bindingError: Exception) {
                        if (effect == null) throw bindingError
                        // An unsupported effect must not prevent original-camera use.
                        effect.close()
                        previewEffect = null
                        effectsDisabled = true
                        currentRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
                        cameraProvider.unbindAll()
                        cameraProvider.bindToLifecycle(lifecycleOwner, selector,
                            UseCaseGroup.Builder().addUseCase(preview).addUseCase(capture)
                                .addUseCase(analysis).setViewPort(viewPort).build())
                    }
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

    /**
     * setFilter 成功表示实时预览管线已经采用该配方；失败时保持上一次有效配方。
     */
    fun setFilter(
        recipe: FilterRecipe,
        callback: (Result<FilterRecipe>) -> Unit,
    ) {
        val effect = previewEffect
        if (sessionId != null && effect == null && recipe.id == FilterCatalog.ORIGINAL) {
            currentRecipe = recipe
            callback(Result.success(recipe))
            return
        }
        if (sessionId == null || effect == null) {
            callback(Result.failure(IllegalStateException("FILTER_NOT_ACTIVE")))
            return
        }
        val applied = effect.updateRecipe(recipe)
        if (!applied) {
            callback(Result.failure(IllegalStateException("FILTER_APPLY_FAILED")))
            return
        }
        val appliedRecipe = effect.lastRecipe()
        currentRecipe = appliedRecipe
        callback(Result.success(appliedRecipe))
    }

    fun isFilterPreviewActive(): Boolean = sessionId != null && previewEffect != null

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

        val captureInfo = capture.resolutionInfo
        val captureConfig = currentConfig
        val captureRotation = resolvedRotation
        val captureViewWidth = previewView?.width ?: 0
        val captureViewHeight = previewView?.height ?: 0
        val captureSensorRotation = camera?.cameraInfo?.getSensorRotationDegrees(captureRotation)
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
                    try {
                    val finalFile = captureStore.commit(temp, requestId)
                    val payload = captureMetadata(finalFile, activeSession, captureInfo, captureConfig, captureRotation, captureViewWidth, captureViewHeight, captureSensorRotation)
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
                    } catch (exception: Exception) {
                        captureInFlight.set(false)
                        captureStore.discard(temp)
                        callback(Result.failure(exception))
                    }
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
        startGeneration++
        provider?.unbindAll()
        imageAnalysis?.clearAnalyzer()
        analysisExecutor?.shutdown()
        analysisExecutor = null
        previewEffect?.close()
        previewEffect = null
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
        info: androidx.camera.core.ResolutionInfo?,
        config: CameraStartConfig,
        displayRotation: Int,
        viewWidth: Int,
        viewHeight: Int,
        sensorRotation: Int?,
    ): Map<String, Any> {
        val raw = readSize(file)
        val exifOrientation = readExifOrientation(file)
        val orientation = CaptureGeometry.exifTransform(exifOrientation, raw.first, raw.second)
        val oriented = orientation.second
        val content = RectData(0f, 0f, viewWidth.toFloat(), viewHeight.toFloat())
        val orientedToView = CaptureGeometry.fill(oriented.first, oriented.second, viewWidth, viewHeight, config.lens == "front")
        val transform = CaptureGeometry.multiply(orientedToView, orientation.first)
        val inverse = CaptureGeometry.inverse(transform)
        val captureSize = info?.resolution
        val crop = info?.cropRect
        val sourceCrop = if (crop == null) emptyMap<String, Int>() else mapOf("x" to crop.left, "y" to crop.top, "w" to crop.width(), "h" to crop.height())
        val sourceRotatedWidth = if (info?.rotationDegrees == 90 || info?.rotationDegrees == 270) crop?.height() else crop?.width()
        val sourceRotatedHeight = if (info?.rotationDegrees == 90 || info?.rotationDegrees == 270) crop?.width() else crop?.height()
        val sourceAspectMatches = sourceRotatedWidth != null && sourceRotatedHeight != null && sourceRotatedHeight > 0 &&
            kotlin.math.abs(sourceRotatedWidth.toDouble()/sourceRotatedHeight - oriented.first.toDouble()/oriented.second) < 0.005
        return mapOf(
            "lens" to config.lens,
            "sessionId" to activeSession,
            "aspectRatio" to config.aspectRatio,
            "path" to file.absolutePath,
            "width" to oriented.first,
            "height" to oriented.second,
            "jpegWidth" to raw.first,
            "jpegHeight" to raw.second,
            "jpegOrientedWidth" to oriented.first,
            "jpegOrientedHeight" to oriented.second,
            "exifOrientation" to exifOrientation,
            "rotationDegrees" to (info?.rotationDegrees ?: -1),
            "previewMirrored" to (config.lens == "front"),
            "jpegMirrored" to false,
            "viewSizePx" to mapOf("width" to viewWidth, "height" to viewHeight),
            "contentRect" to content.toMap(),
            "cropRect" to RectData(0f, 0f, 1f, 1f).toMap(),
            "cropSpace" to "normalized_capture",
            "sourceWidth" to (captureSize?.width ?: raw.first),
            "sourceHeight" to (captureSize?.height ?: raw.second),
            "schemaVersion" to "w023-r1",
            "expectedOrientedAspectRatio" to viewWidth.toDouble()/viewHeight,
            "actualOrientedAspectRatio" to oriented.first.toDouble()/oriented.second,
            "aspectMatchesPreview" to (kotlin.math.abs(oriented.first.toDouble()/oriented.second - viewWidth.toDouble()/viewHeight) < 0.005),
            "sourceCropNormalized" to (if (crop != null && captureSize != null) mapOf(
                "x" to crop.left.toDouble()/captureSize.width,"y" to crop.top.toDouble()/captureSize.height,
                "w" to crop.width().toDouble()/captureSize.width,"h" to crop.height().toDouble()/captureSize.height) else emptyMap<String,Double>()),
            "displayRotationDegrees" to rotationDegrees(displayRotation),
            "sensorToTargetRotationDegrees" to (sensorRotation ?: -1),
            "exifOrientationStatus" to (if (exifOrientation in 1..8) "known" else "unknown"),
            "orientationBasis" to (if (exifOrientation in 1..8) "jpeg_exif" else "encoded_pixels_unrotated_unknown_exif"),
            "sourceSpace" to "CameraX_ImageCapture_ResolutionInfo_buffer_pixels",
            "sourceCropRect" to sourceCrop,
            "sourceRotationDegrees" to (info?.rotationDegrees ?: -1),
            "sourceToOrientedJpegMatrix" to (if (sourceAspectMatches && crop != null && crop.width()>0 && crop.height()>0)
                CaptureGeometry.sourceCropToJpeg(crop.left,crop.top,crop.width(),crop.height(),info.rotationDegrees,oriented.first,oriented.second) else emptyList<Float>()),
            "sourceMappingStatus" to (if (sourceAspectMatches) "CameraX_ResolutionInfo_crop_and_rotation_model_pending_device_validation" else "unavailable_source_crop_rotation_and_JPEG_aspect_disagree"),
            "previewViewPort" to mapOf("width" to viewWidth,"height" to viewHeight,"targetRotation" to displayRotation),
            "cropRectMeaning" to "full_post_viewport_JPEG; sourceCropRect is the source buffer crop",
            "matrixInputSpace" to "raw_JPEG_pixel_edges_before_EXIF",
            "orientedJpegToViewMatrix" to orientedToView,
            "matrixStatus" to (if (exifOrientation in 1..8) "EXIF_plus_FILL_CENTER_shared_ViewPort_model_pending_device_validation" else "unknown_EXIF_encoded_pixel_model_pending_device_validation"),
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
            ExifInterface.ORIENTATION_UNDEFINED,
        )

    private fun resolveRotation(
        config: CameraStartConfig,
        view: PreviewView,
    ): Int {
        if (config.targetRotation >= 0) return config.targetRotation
        return view.display?.rotation ?: Surface.ROTATION_0
    }

    private fun rotationDegrees(rotation: Int): Int = when (rotation) {
        Surface.ROTATION_90 -> 90
        Surface.ROTATION_180 -> 180
        Surface.ROTATION_270 -> 270
        else -> 0
    }

}
