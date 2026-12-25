package com.guangji.photoguide.vision

import android.graphics.Bitmap
import android.graphics.Matrix
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.view.View
import androidx.camera.core.ImageProxy
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.pose.Pose
import com.google.mlkit.vision.pose.PoseDetection
import com.google.mlkit.vision.pose.PoseDetector
import com.google.mlkit.vision.pose.defaults.PoseDetectorOptions
import com.google.mlkit.vision.pose.PoseLandmark
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicInteger

/**
 * W05.0 原生视觉发布器（ML Kit Pose Detection 单人体实验）。
 *
 * 只发 vision.state / vision.geometry / vision.result；旧 frame 由 FrameAnalyzer 保留。
 * 分析线程只负责把 ImageProxy 复制成 upright crop Bitmap，推理和事件发布都在主线程串行。
 */
class VisionRuntime(
    private val sessionId: String,
    private val lens: String,
    private val aspectRatio: String,
    private val previewView: View?,
    private val zoomProvider: () -> Float? = { null },
    private val onEvent: (Map<String, Any?>) -> Unit,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val mainExecutor = Executor { command -> mainHandler.post(command) }
    private val publisher = VisionEventPublisher(sessionId)
    private val frameCounter = AtomicInteger(0)
    private val detectorOptions: PoseDetectorOptions by lazy {
        PoseDetectorOptions.Builder()
            .setDetectorMode(PoseDetectorOptions.STREAM_MODE)
            .build()
    }

    @Volatile private var active = false
    private var detector: PoseDetector? = null
    private var pending: PendingFrame? = null
    private var inFlight = false
    private var geometryId = 0
    private var currentGeometry: VisionGeometrySnapshot? = null
    private var lastGeometryReceivedAtMs = 0L
    private var currentState: String? = null
    private var currentCapabilities: Map<String, Any?>? = null
    private var currentError: Map<String, Any?>? = null

    private data class PendingFrame(
        val bitmap: Bitmap,
        val geometry: VisionGeometrySnapshot,
        val frameId: Int,
        val receivedAtMs: Long,
        val imageWidth: Int,
        val imageHeight: Int,
    )

    fun start() {
        mainHandler.post {
            if (active || currentState == VisionProtocol.STATE_READY) return@post
            active = true
            currentState = VisionProtocol.STATE_LOADING
            currentCapabilities = null
            currentError = null
            onEvent(publisher.state(VisionProtocol.STATE_LOADING))
            try {
                detector = PoseDetection.getClient(detectorOptions)
                currentState = VisionProtocol.STATE_READY
                currentCapabilities = VisionProtocol.capabilities()
                onEvent(publisher.state(VisionProtocol.STATE_READY, currentCapabilities))
            } catch (error: Throwable) {
                active = false
                currentState = VisionProtocol.STATE_INIT_FAILED
                currentCapabilities = null
                currentError = VisionProtocol.error(
                    code = "MODEL_INIT_FAILED",
                    retryable = true,
                    detail = "ML Kit pose client initialization failed",
                )
                onEvent(publisher.state(VisionProtocol.STATE_INIT_FAILED, error = currentError))
            }
        }
    }

    fun stop() {
        mainHandler.post {
            if (!active && detector == null && currentState == VisionProtocol.STATE_STOPPED) {
                return@post
            }
            active = false
            pending?.bitmap?.let { if (!it.isRecycled) it.recycle() }
            pending = null
            inFlight = false
            try {
                detector?.close()
            } catch (_: Throwable) {
            }
            detector = null
            currentState = VisionProtocol.STATE_STOPPED
            currentCapabilities = null
            currentError = null
            onEvent(publisher.state(VisionProtocol.STATE_STOPPED))
        }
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

    /**
     * 由 FrameAnalyzer 在分析线程调用。必须在返回前完成位图复制，ImageProxy 随后由
     * FrameAnalyzer 的 finally 关闭；本类不持有 ImageProxy。
     */
    fun onImage(image: ImageProxy) {
        if (!active) return
        val view = previewView ?: return
        if (!view.isAttachedToWindow || view.width <= 0 || view.height <= 0) return
        val frameId = frameCounter.incrementAndGet()
        val receivedAt = SystemClock.elapsedRealtime()
        val crop = image.cropRect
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
            zoomRatio = zoomProvider(),
        ) ?: return
        val bitmap = try {
            uprightCropBitmap(image)
        } catch (_: Throwable) {
            mainHandler.post { publishPreprocessFailure(geometry, frameId, receivedAt) }
            return
        }
        mainHandler.post {
            handleFrame(
                PendingFrame(
                    bitmap = bitmap,
                    geometry = geometry,
                    frameId = frameId,
                    receivedAtMs = receivedAt,
                    imageWidth = bitmap.width,
                    imageHeight = bitmap.height,
                ),
            )
        }
    }

    private fun handleFrame(frame: PendingFrame) {
        if (!active) {
            recycle(frame.bitmap)
            return
        }
        val geometry = ensureGeometry(frame.geometry, frame.receivedAtMs)
        if (geometry == null) {
            recycle(frame.bitmap)
            return
        }
        val normalized = frame.copy(geometry = geometry)
        if (inFlight) {
            val replaced = pending
            if (replaced != null) {
                // Only skip events for a still-current geometry; old-geometry samples are dropped.
                if (replaced.geometry.signature == geometry.signature) {
                    onEvent(
                        publisher.result(
                            geometryId = geometry.geometryId,
                            frameId = replaced.frameId,
                            frameReceivedAtMs = replaced.receivedAtMs,
                            completedAtMs = maxOf(SystemClock.elapsedRealtime(), replaced.receivedAtMs),
                            status = VisionProtocol.STATUS_SKIPPED,
                        ),
                    )
                }
                recycle(replaced.bitmap)
            }
            pending = normalized
            return
        }
        startInference(normalized)
    }

    private fun ensureGeometry(
        snapshot: VisionGeometrySnapshot,
        receivedAtMs: Long,
    ): VisionGeometrySnapshot? {
        val current = currentGeometry
        if (current == null || current.signature != snapshot.signature) {
            if (current != null && receivedAtMs < lastGeometryReceivedAtMs) return null
            geometryId += 1
            val updated = snapshot.copy(geometryId = geometryId)
            currentGeometry = updated
            lastGeometryReceivedAtMs = receivedAtMs
            onEvent(publisher.geometry(updated.geometryId, updated))
            return updated
        }
        return current
    }

    private fun startInference(frame: PendingFrame) {
        val poseDetector = detector
        if (!active || poseDetector == null) {
            recycle(frame.bitmap)
            return
        }
        inFlight = true
        val startedAt = SystemClock.elapsedRealtime()
        val inputImage = try {
            InputImage.fromBitmap(frame.bitmap, 0)
        } catch (_: Throwable) {
            inFlight = false
            publishInferenceFailure(frame, startedAt, "PREPROCESS_FAILED", "InputImage creation failed")
            recycle(frame.bitmap)
            startPending()
            return
        }
        val task = try {
            poseDetector.process(inputImage)
        } catch (_: Throwable) {
            inFlight = false
            publishInferenceFailure(frame, startedAt, "INFERENCE_FAILED", "ML Kit pose task failed")
            recycle(frame.bitmap)
            startPending()
            return
        }
        task.addOnCompleteListener(mainExecutor) { completed ->
            val completedAt = maxOf(SystemClock.elapsedRealtime(), frame.receivedAtMs)
            inFlight = false
            val current = currentGeometry
            val geometryMatches =
                active && current != null && current.signature == frame.geometry.signature
            if (geometryMatches && current != null) {
                val pose = if (completed.isSuccessful) completed.result else null
                if (completed.isSuccessful) {
                    val subject = buildSubject(pose, frame)
                    val status = when {
                        subject == null -> VisionProtocol.STATUS_OK
                        subject.second -> VisionProtocol.STATUS_OK
                        else -> VisionProtocol.STATUS_PARTIAL
                    }
                    val subjects = if (subject == null) emptyList() else listOf(subject.first)
                    onEvent(
                        publisher.result(
                            geometryId = current.geometryId,
                            frameId = frame.frameId,
                            frameReceivedAtMs = frame.receivedAtMs,
                            completedAtMs = completedAt,
                            status = status,
                            subjects = subjects,
                            inferenceMs = (completedAt - startedAt).toDouble(),
                        ),
                    )
                } else {
                    onEvent(
                        publisher.result(
                            geometryId = current.geometryId,
                            frameId = frame.frameId,
                            frameReceivedAtMs = frame.receivedAtMs,
                            completedAtMs = completedAt,
                            status = VisionProtocol.STATUS_INFERENCE_FAILED,
                            inferenceMs = (completedAt - startedAt).toDouble(),
                            error = VisionProtocol.error(
                                code = "INFERENCE_FAILED",
                                retryable = true,
                                detail = "ML Kit pose task failed",
                            ),
                        ),
                    )
                }
            }
            recycle(frame.bitmap)
            startPending()
        }
    }

    private fun startPending() {
        if (!active) {
            pending?.bitmap?.let(::recycle)
            pending = null
            return
        }
        val next = pending
        pending = null
        if (next != null) handleFrame(next)
    }

    private fun publishPreprocessFailure(
        geometry: VisionGeometrySnapshot,
        frameId: Int,
        receivedAtMs: Long,
    ) {
        if (!active) return
        val current = ensureGeometry(geometry, receivedAtMs) ?: return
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
        val current = currentGeometry ?: return
        if (!active || current.signature != frame.geometry.signature) return
        val completedAt = maxOf(SystemClock.elapsedRealtime(), frame.receivedAtMs)
        onEvent(
            publisher.result(
                geometryId = current.geometryId,
                frameId = frame.frameId,
                frameReceivedAtMs = frame.receivedAtMs,
                completedAtMs = completedAt,
                status = VisionProtocol.STATUS_INFERENCE_FAILED,
                inferenceMs = (completedAt - startedAt).toDouble(),
                error = VisionProtocol.error(code = code, retryable = true, detail = detail),
            ),
        )
    }

    private fun buildSubject(
        pose: Pose?,
        frame: PendingFrame,
    ): Pair<Map<String, Any?>, Boolean>? {
        if (pose == null || pose.allPoseLandmarks.isEmpty()) return null
        val width = frame.imageWidth.toDouble()
        val height = frame.imageHeight.toDouble()
        val keypoints = mutableListOf<Map<String, Any?>>()
        val validPoints = mutableListOf<Pair<Double, Double>>()
        var truncated = false
        for ((name, type) in KEYPOINT_TYPES) {
            val landmark = pose.getPoseLandmark(type)
            val position = landmark?.position
            val valid = landmark != null && position != null &&
                landmark.inFrameLikelihood >= 0.5f &&
                position.x.isFinite() && position.y.isFinite()
            val keypoint = mutableMapOf<String, Any?>(
                "name" to name,
                "valid" to valid,
            )
            if (valid) {
                val x = position!!.x.toDouble() / width
                val y = position.y.toDouble() / height
                keypoint["x"] = x
                keypoint["y"] = y
                validPoints += x to y
                if (x < 0.0 || x > 1.0 || y < 0.0 || y > 1.0) truncated = true
            }
            keypoints += keypoint
        }
        val box = if (validPoints.size >= 2) {
            val margin = 0.04
            val left = validPoints.minOf { it.first } - margin
            val top = validPoints.minOf { it.second } - margin
            val right = validPoints.maxOf { it.first } + margin
            val bottom = validPoints.maxOf { it.second } + margin
            if (right > left && bottom > top) {
                listOf(left, top, right, bottom)
            } else null
        } else null
        val complete = keypoints.all { it["valid"] == true } && box != null && !truncated
        val subject = mutableMapOf<String, Any?>(
            "subjectId" to "person-1",
            "keypoints" to keypoints,
        )
        if (box != null) {
            subject["box"] = box
            subject["boxSource"] = "poseDerived"
        }
        if (truncated) subject["qualityFlags"] = listOf("truncatedByCrop")
        return subject to complete
    }

    private fun uprightCropBitmap(image: ImageProxy): Bitmap {
        val full = image.toBitmap()
        val crop = image.cropRect
        val cropped = if (
            crop.left == 0 && crop.top == 0 &&
            crop.width() == full.width && crop.height() == full.height
        ) {
            full
        } else {
            Bitmap.createBitmap(full, crop.left, crop.top, crop.width(), crop.height()).also {
                full.recycle()
            }
        }
        val rotation = ((image.imageInfo.rotationDegrees % 360) + 360) % 360
        if (rotation == 0) return cropped
        val matrix = Matrix().apply { postRotate(rotation.toFloat()) }
        val rotated = Bitmap.createBitmap(
            cropped, 0, 0, cropped.width, cropped.height, matrix, true,
        )
        if (rotated !== cropped) cropped.recycle()
        return rotated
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
