package com.guangji.photoguide.vision

import android.graphics.Bitmap
import android.graphics.ImageFormat
import android.graphics.Matrix
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import androidx.camera.view.PreviewView
import androidx.camera.core.ImageProxy
import androidx.camera.core.ZoomState
import androidx.lifecycle.LiveData
import androidx.lifecycle.Observer
import com.guangji.photoguide.BuildConfig
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.pose.Pose
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.PoseDetector
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import com.google.mlkit.vision.pose.PoseLandmark
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger
import java.util.UUID
import java.io.ByteArrayOutputStream

/**
 * W05.0 原生视觉发布器（ML Kit Pose Detection 单人体实验）。
 *
 * 只发 vision.state / vision.geometry / vision.result；旧 frame 由 FrameAnalyzer 保留。
 * 分析线程复制 upright crop Bitmap；主线程调度异步推理并串行发布事件。
 */
class VisionRuntime(
    private val sessionId: String,
    private val lens: String,
    private val aspectRatio: String,
    private var previewView: View?,
    private var zoomState: LiveData<ZoomState>?,
    private val onEvent: (Map<String, Any?>) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val publisher = VisionEventPublisher(sessionId)
    private val frameCounter = AtomicInteger(0)
    private class CalibrationRequest(
        val geometryId: Int,
        val reply: (Map<String, Any>?) -> Unit,
    ) {
        var claimed = false
    }
    private var calibration: CalibrationRequest? = null
    private var encodingCalibration = false
    private val admission = VisionFrameAdmission()
    private val busyBeforePreprocess = AtomicInteger(0)
    private val preprocessStarted = AtomicInteger(0)
    private val droppedBeforeInference = AtomicInteger(0)
    private val droppedStaleGeometry = AtomicInteger(0)
    private val detectorOptions: PoseDetectorOptions by lazy {
        PoseDetectorOptions.Builder()
            .setDetectorMode(PoseDetectorOptions.STREAM_MODE)
            .build()
    }

    @Volatile private var active = false
    @Volatile private var preview: PreviewStamp? = null
    private var detector: PoseDetector? = null
    private val mailbox = Any()
    private var pending: PendingFrame? = null
    private var inFlight = false
    @Volatile private var latestInputShape: InputShape? = null
    private var geometryId = 0
    private var currentGeometry: VisionGeometrySnapshot? = null
    private var lastPublishedFrame = 0
    private var currentState: String? = null
    private var currentCapabilities: Map<String, Any?>? = null
    private var currentError: Map<String, Any?>? = null
    private data class PreviewStamp(val width: Int, val height: Int, val zoom: Float?)
    private data class InputShape(
        val width: Int, val height: Int, val left: Int, val top: Int,
        val right: Int, val bottom: Int, val rotation: Int,
    )
    private val layoutListener = View.OnLayoutChangeListener { _, _, _, _, _, _, _, _, _ ->
        refreshPreview()
    }
    private val attachmentListener = object : View.OnAttachStateChangeListener {
        override fun onViewAttachedToWindow(view: View) = refreshPreview()
        override fun onViewDetachedFromWindow(view: View) {
            preview = null
            currentGeometry = null
        }
    }
    private val zoomObserver = Observer<ZoomState> { refreshPreview() }

    private fun refreshPreview() {
        val view = previewView
        val next = if (view != null && view.isAttachedToWindow && view.width > 0 && view.height > 0) {
            PreviewStamp(view.width, view.height, zoomState?.value?.zoomRatio)
        } else null
        if (preview != next) {
            preview = next
            currentGeometry = null
        }
    }

    private data class PendingFrame(
        val bitmap: Bitmap,
        val geometry: VisionGeometrySnapshot,
        val frameId: Int,
        val receivedAtMs: Long,
        val preparedAtMs: Long,
        val previewStamp: PreviewStamp,
        val inputShape: InputShape,
        val imageWidth: Int,
        val imageHeight: Int,
    )

    fun start() {
        if (currentState != null) return
        currentState = VisionProtocol.STATE_LOADING
        onEvent(publisher.state(VisionProtocol.STATE_LOADING))
        try {
            detector = PoseDetection.getClient(detectorOptions)
            previewView?.addOnLayoutChangeListener(layoutListener)
            previewView?.addOnAttachStateChangeListener(attachmentListener)
            zoomState?.observeForever(zoomObserver)
            refreshPreview()
        } catch (_: Throwable) {
            detachPreview()
            closeDetector()
            currentState = VisionProtocol.STATE_INIT_FAILED
            currentError = VisionProtocol.error(
                code = "MODEL_INIT_FAILED",
                retryable = true,
                detail = "ML Kit pose client initialization failed",
            )
            onEvent(publisher.state(VisionProtocol.STATE_INIT_FAILED, error = currentError))
            return
        }
        active = true
        currentState = VisionProtocol.STATE_READY
        currentCapabilities = VisionProtocol.capabilities()
        onEvent(publisher.state(VisionProtocol.STATE_READY, currentCapabilities))
    }

    fun stop() {
        calibration?.let { finishCalibration(it, null) }
        if (currentState == VisionProtocol.STATE_STOPPED) return
        synchronized(mailbox) {
            active = false
            admission.stop()
            pending?.let {
                recycle(it.bitmap)
                admission.release()
            }
            pending = null
        }
        detachPreview()
        // The outstanding Task owns its input until its completion callback.
        if (!inFlight) closeDetector()
        currentState = VisionProtocol.STATE_STOPPED
        currentCapabilities = null
        currentError = null
        onEvent(publisher.state(VisionProtocol.STATE_STOPPED))
    }

    private fun detachPreview() {
        preview = null
        currentGeometry = null
        previewView?.removeOnLayoutChangeListener(layoutListener)
        previewView?.removeOnAttachStateChangeListener(attachmentListener)
        zoomState?.removeObserver(zoomObserver)
        previewView = null
        zoomState = null
    }

    private fun closeDetector() {
        try {
            detector?.close()
        } catch (_: Throwable) {
        }
        detector = null
    }

    /** 订阅恢复时由 CameraBridge 在主线程调用，返回新的 state/geometry 快照。 */
    fun snapshotEvents(): List<Map<String, Any?>> {
        val state = currentState ?: return emptyList()
        val events = mutableListOf<Map<String, Any?>>()
        events += publisher.state(state, currentCapabilities, currentError)
        currentGeometry?.let { geometry ->
            events += publisher.geometry(geometry.geometryId, geometry)
        }
        return events
    }

    /** Main-thread watermark for a new zoom request on the same session. */
    fun publishedGeometryId(): Int = geometryId

    /**
     * 由 FrameAnalyzer 在分析线程调用。必须在返回前完成位图复制，ImageProxy 随后由
     * FrameAnalyzer 的 finally 关闭；本类不持有 ImageProxy。
     */
    fun onImage(image: ImageProxy): Boolean {
        if (!active) return false
        val view = preview ?: return false
        val receivedAt = SystemClock.elapsedRealtime()
        val crop = image.cropRect
        val shape = InputShape(image.width, image.height, crop.left, crop.top,
            crop.right, crop.bottom, image.imageInfo.rotationDegrees)
        latestInputShape = shape
        if (!admission.tryAcquire()) {
            busyBeforePreprocess.incrementAndGet()
            return false
        }
        val frameId = frameCounter.incrementAndGet()
        val geometry = VisionGeometryCalculator.fromAnalysis(
            lens = lens,
            aspectRatio = aspectRatio,
            analysisWidth = image.width,
            analysisHeight = image.height,
            cropLeft = crop.left,
            cropTop = crop.top,
            cropRight = crop.right,
            cropBottom = crop.bottom,
            rotationDegrees = image.imageInfo.rotationDegrees,
            previewWidth = view.width,
            previewHeight = view.height,
            previewMirrored = lens == "front",
            zoomRatio = view.zoom,
        )
        if (geometry == null) {
            admission.release()
            return true
        }
        preprocessStarted.incrementAndGet()
        val bitmap = try {
            uprightCropBitmap(image)
        } catch (_: Throwable) {
            if (!mainHandler.post {
                    try {
                        if (latestInputShape == shape) {
                            publishPreprocessFailure(geometry, view, frameId, receivedAt)
                        }
                    } finally {
                        admission.release()
                    }
                }) admission.release()
            return true
        }
        val preparedAt = SystemClock.elapsedRealtime()
        synchronized(mailbox) {
            if (!active || preview !== view) {
                if (active) droppedStaleGeometry.incrementAndGet()
                recycle(bitmap)
                admission.release()
                return true
            }
            pending =
                PendingFrame(
                    bitmap = bitmap,
                    geometry = geometry,
                    frameId = frameId,
                    receivedAtMs = receivedAt,
                    preparedAtMs = preparedAt,
                    previewStamp = view,
                    inputShape = shape,
                    imageWidth = bitmap.width,
                    imageHeight = bitmap.height,
                )
            if (!mainHandler.post { drainLatest() }) {
                pending = null
                recycle(bitmap)
                admission.release()
            }
        }
        return true
    }

    fun requestCalibration(expectedSession: String?, expectedGeometry: Int?, reply: (Map<String, Any>?) -> Unit) {
        if (!active || expectedSession != sessionId || expectedGeometry == null ||
            expectedGeometry != currentGeometry?.geometryId || calibration != null || encodingCalibration) {
            reply(null)
            return
        }
        val request = CalibrationRequest(expectedGeometry, reply)
        calibration = request
        mainHandler.postDelayed({ finishCalibration(request, null) }, 2500)
    }

    fun calibrationMatches(expectedSession: String?, expectedGeometry: Int?, rotation: Int?): Boolean =
        active && expectedSession == sessionId && expectedGeometry != null &&
            expectedGeometry == currentGeometry?.geometryId && preview != null &&
            previewView?.display?.rotation?.times(90) == rotation

    private fun finishCalibration(request: CalibrationRequest, data: Map<String, Any>?) {
        if (calibration !== request) return
        calibration = null
        request.reply(data)
    }

    private fun snapshotCalibration(
        request: CalibrationRequest, analysis: Bitmap, frameGeometry: VisionGeometrySnapshot,
        stamp: PreviewStamp, frameId: Int, receivedAt: Long,
    ) {
        val view = previewView as? PreviewView
        val geometry = currentGeometry
        val snapshot = if (calibration === request && active && view != null &&
            preview === stamp && geometry?.geometryId == request.geometryId &&
            geometry.signature == frameGeometry.signature &&
            stamp.zoom != null && kotlin.math.abs(stamp.zoom - 1f) < .001f &&
            stamp.width.toLong() * stamp.height <= 5_000_000L &&
            view.previewStreamState.value == PreviewView.StreamState.STREAMING &&
            SystemClock.elapsedRealtime() - receivedAt <= 250L) {
            runCatching { view.bitmap }.getOrNull()
        } else null
        val readAt = SystemClock.elapsedRealtime()
        if (snapshot == null || geometry == null || snapshot.width != geometry.previewWidth ||
            snapshot.height != geometry.previewHeight || readAt - receivedAt > 250L) {
            analysis.recycle()
            snapshot?.recycle()
            finishCalibration(request, null)
            return
        }
        val displayRotation = (view?.display?.rotation ?: 0) * 90
        val zoom = checkNotNull(stamp.zoom)
        encodingCalibration = true
        Thread {
            val data = runCatching {
                mapOf<String, Any>(
                    "id" to UUID.randomUUID().toString(),
                    "geometry" to VisionProtocol.geometry(sessionId, 1, readAt, geometry.geometryId, geometry),
                    "modelInputSizePx" to listOf(analysis.width, analysis.height),
                    "frameId" to frameId,
                    "displayRotationDegrees" to displayRotation,
                    "analysisReceivedAtMs" to receivedAt,
                    "previewReadAtMs" to readAt,
                    "zoom" to zoom.toDouble(),
                    "analysisImage" to encodeCalibrationPng(analysis),
                    "previewImage" to encodeCalibrationPng(snapshot),
                )
            }.getOrNull()
            analysis.recycle()
            snapshot.recycle()
            mainHandler.post {
                encodingCalibration = false
                finishCalibration(request, data.takeIf {
                    active && preview === stamp && currentGeometry?.geometryId == request.geometryId
                })
            }
        }.start()
    }

    private fun encodeCalibrationPng(bitmap: Bitmap): ByteArray =
        ByteArrayOutputStream().use { output ->
            check(bitmap.compress(Bitmap.CompressFormat.PNG, 100, output))
            output.toByteArray()
        }

    private fun drainLatest() {
        val frame = synchronized(mailbox) {
            val prepared = pending ?: return
            pending = null
            prepared
        }
        if (!active || frame.previewStamp !== preview || frame.inputShape != latestInputShape) {
            if (active) droppedStaleGeometry.incrementAndGet()
            recycle(frame.bitmap)
            admission.release()
            return
        }
        val geometry = ensureGeometry(frame.geometry)
        startInference(frame.copy(geometry = geometry))
    }

    private fun ensureGeometry(snapshot: VisionGeometrySnapshot): VisionGeometrySnapshot {
        val current = currentGeometry
        if (current == null || current.signature != snapshot.signature) {
            geometryId += 1
            val updated = snapshot.copy(geometryId = geometryId)
            currentGeometry = updated
            onEvent(publisher.geometry(updated.geometryId, updated))
            return updated
        }
        return current
    }

    private fun startInference(frame: PendingFrame) {
        val poseDetector = detector
        if (!active || poseDetector == null) {
            recycle(frame.bitmap)
            admission.release()
            return
        }
        val startedAt = SystemClock.elapsedRealtime()
        if (!visionFrameCanStart(frame.receivedAtMs, startedAt)) {
            droppedBeforeInference.incrementAndGet()
            recycle(frame.bitmap)
            admission.release()
            return
        }
        inFlight = true
        val inputImage = try {
            InputImage.fromBitmap(frame.bitmap, 0)
        } catch (_: Throwable) {
            finishBeforeTask(frame, startedAt, "PREPROCESS_FAILED", "InputImage creation failed")
            return
        }
        val task = try {
            poseDetector.process(inputImage)
        } catch (_: Throwable) {
            finishBeforeTask(frame, startedAt, "INFERENCE_FAILED", "ML Kit pose task failed")
            return
        }
        var callbackDispatchMs = 0L
        val measuredExecutor = Executor { command ->
            val queuedAt = SystemClock.elapsedRealtime()
            mainHandler.post {
                callbackDispatchMs = SystemClock.elapsedRealtime() - queuedAt
                command.run()
            }
        }
        task.addOnCompleteListener(measuredExecutor) { completed ->
            try {
                if (!isCurrent(frame)) {
                    if (active && (preview !== frame.previewStamp ||
                        frame.inputShape != latestInputShape ||
                        currentGeometry?.geometryId != frame.geometry.geometryId)) {
                        droppedStaleGeometry.incrementAndGet()
                    }
                    return@addOnCompleteListener
                }
                if (!completed.isSuccessful) {
                    publishInferenceFailure(frame, startedAt, "INFERENCE_FAILED", "ML Kit pose task failed")
                    return@addOnCompleteListener
                }
                val completedAt = maxOf(SystemClock.elapsedRealtime(), frame.receivedAtMs)
                val rawPoints = rawKeypoints(completed.result)
                val validPoints = VisionPointPolicy.validPoints(
                    rawPoints, frame.imageWidth, frame.imageHeight,
                )
                val (status, subjects) = poseResult(validPoints)
                // Debug diagnostics are additive; they never affect status/subjects or the scheduler.
                val debug = runCatching {
                    VisionPointPolicy.debugObjectIf(
                        BuildConfig.DEBUG, rawPoints, frame.imageWidth, frame.imageHeight,
                    )
                }.getOrNull()
                lastPublishedFrame = frame.frameId
                onEvent(publisher.result(
                    geometryId = frame.geometry.geometryId,
                    frameId = frame.frameId,
                    frameReceivedAtMs = frame.receivedAtMs,
                    completedAtMs = completedAt,
                    status = status,
                    subjects = subjects,
                    inferenceMs = (completedAt - startedAt).toDouble(),
                    debug = debug,
                ) + ("performance" to mapOf(
                    "preprocessMs" to frame.preparedAtMs - frame.receivedAtMs,
                    "pendingWaitMs" to startedAt - frame.preparedAtMs,
                    "ageAtInferenceStartMs" to startedAt - frame.receivedAtMs,
                    "callbackDispatchMs" to callbackDispatchMs,
                    "pendingReplacedCount" to 0,
                    "busyBeforePreprocessCount" to busyBeforePreprocess.get(),
                    "preprocessStartedCount" to preprocessStarted.get(),
                    "droppedBeforeInferenceCount" to droppedBeforeInference.get(),
                    "droppedStaleGeometryCount" to droppedStaleGeometry.get(),
                )))
            } catch (_: Exception) {
                publishInferenceFailure(frame, startedAt, "INFERENCE_FAILED", "Pose output processing failed")
            } finally {
                recycle(frame.bitmap)
                inFlight = false
                admission.release()
                if (!active) closeDetector()
            }
        }
        val request = calibration
        if (request != null && !request.claimed) {
            request.claimed = true
            val copy = runCatching {
                if (frame.imageWidth.toLong() * frame.imageHeight > 5_000_000L) null
                else frame.bitmap.copy(Bitmap.Config.ARGB_8888, false)
            }.getOrNull()
            if (copy == null) finishCalibration(request, null)
            else snapshotCalibration(request, copy, frame.geometry, frame.previewStamp, frame.frameId, frame.receivedAtMs)
        }
    }

    private fun finishBeforeTask(frame: PendingFrame, startedAt: Long, code: String, detail: String) {
        try {
            publishInferenceFailure(frame, startedAt, code, detail)
        } finally {
            recycle(frame.bitmap)
            inFlight = false
            admission.release()
        }
    }

    private fun isCurrent(frame: PendingFrame): Boolean =
        active && preview === frame.previewStamp &&
            frame.inputShape == latestInputShape &&
            currentGeometry?.geometryId == frame.geometry.geometryId &&
            frame.frameId > lastPublishedFrame

    private fun publishPreprocessFailure(
        geometry: VisionGeometrySnapshot,
        view: PreviewStamp,
        frameId: Int,
        receivedAtMs: Long,
    ) {
        if (!active || preview !== view || frameId <= lastPublishedFrame) return
        val current = ensureGeometry(geometry)
        lastPublishedFrame = frameId
        val completedAt = maxOf(SystemClock.elapsedRealtime(), receivedAtMs)
        onEvent(
            publisher.result(
                geometryId = current.geometryId,
                frameId = frameId,
                frameReceivedAtMs = receivedAtMs,
                completedAtMs = completedAt,
                status = VisionProtocol.STATUS_INFERENCE_FAILED,
                error = VisionProtocol.error(
                    code = "PREPROCESS_FAILED",
                    retryable = true,
                    detail = "YUV crop/rotation failed",
                ),
            ),
        )
    }

    private fun publishInferenceFailure(
        frame: PendingFrame,
        startedAt: Long,
        code: String,
        detail: String,
    ) {
        if (!isCurrent(frame)) return
        lastPublishedFrame = frame.frameId
        val completedAt = maxOf(SystemClock.elapsedRealtime(), frame.receivedAtMs)
        onEvent(
            publisher.result(
                geometryId = frame.geometry.geometryId,
                frameId = frame.frameId,
                frameReceivedAtMs = frame.receivedAtMs,
                completedAtMs = completedAt,
                status = VisionProtocol.STATUS_INFERENCE_FAILED,
                inferenceMs = (completedAt - startedAt).toDouble(),
                error = VisionProtocol.error(code = code, retryable = true, detail = detail),
            ),
        )
    }

    private fun rawKeypoints(pose: Pose?): List<RawVisionPoint> {
        if (pose == null || pose.allPoseLandmarks.isEmpty()) {
            return KEYPOINT_TYPES.map { (name, _) ->
                RawVisionPoint(name, present = false, null, null, null)
            }
        }
        return KEYPOINT_TYPES.map { (name, type) ->
            val landmark = pose.getPoseLandmark(type)
            val position = landmark?.position
            RawVisionPoint(
                name = name,
                present = landmark != null,
                positionX = position?.x?.toDouble(),
                positionY = position?.y?.toDouble(),
                inFrameLikelihood = landmark?.inFrameLikelihood?.toDouble(),
            )
        }
    }

    private fun uprightCropBitmap(image: ImageProxy): Bitmap {
        require(image.format == ImageFormat.YUV_420_888)
        var owned = image.toBitmap()
        try {
            require(owned.width == image.width && owned.height == image.height)
            fun replace(next: Bitmap) {
                if (next !== owned) recycle(owned)
                owned = next
            }
            val crop = image.cropRect
            val rotation = image.imageInfo.rotationDegrees
            val matrix = if (rotation == 0) null else Matrix().apply { postRotate(rotation.toFloat()) }
            replace(Bitmap.createBitmap(owned, crop.left, crop.top, crop.width(), crop.height(), matrix, true))
            return owned
        } catch (error: Throwable) {
            recycle(owned)
            throw error
        }
    }

    private fun recycle(bitmap: Bitmap) {
        if (!bitmap.isRecycled) bitmap.recycle()
    }

    companion object {
        private val KEYPOINT_TYPES = listOf(
            "nose" to PoseLandmark.NOSE,
            "leftEye" to PoseLandmark.LEFT_EYE,
            "rightEye" to PoseLandmark.RIGHT_EYE,
            "leftEar" to PoseLandmark.LEFT_EAR,
            "rightEar" to PoseLandmark.RIGHT_EAR,
            "leftShoulder" to PoseLandmark.LEFT_SHOULDER,
            "rightShoulder" to PoseLandmark.RIGHT_SHOULDER,
            "leftElbow" to PoseLandmark.LEFT_ELBOW,
            "rightElbow" to PoseLandmark.RIGHT_ELBOW,
            "leftWrist" to PoseLandmark.LEFT_WRIST,
            "rightWrist" to PoseLandmark.RIGHT_WRIST,
            "leftHip" to PoseLandmark.LEFT_HIP,
            "rightHip" to PoseLandmark.RIGHT_HIP,
            "leftKnee" to PoseLandmark.LEFT_KNEE,
            "rightKnee" to PoseLandmark.RIGHT_KNEE,
            "leftAnkle" to PoseLandmark.LEFT_ANKLE,
            "rightAnkle" to PoseLandmark.RIGHT_ANKLE,
        )
    }
}
