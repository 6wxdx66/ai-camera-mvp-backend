package com.guangji.photoguide.vision

import android.os.SystemClock

/** W05.0 native event map vocabulary. Version is provisional v1. */
object VisionProtocol {
    const val VERSION = 1
    const val STATE_LOADING = "loading"
    const val STATE_READY = "ready"
    const val STATE_UNSUPPORTED = "unsupported"
    const val STATE_INIT_FAILED = "initFailed"
    const val STATE_STOPPED = "stopped"

    const val STATUS_OK = "ok"
    const val STATUS_PARTIAL = "partial"
    const val STATUS_SKIPPED = "skipped"
    const val STATUS_INFERENCE_FAILED = "inferenceFailed"

    val keypointNames: List<String> = listOf(
        "nose",
        "leftEye", "rightEye",
        "leftEar", "rightEar",
        "leftShoulder", "rightShoulder",
        "leftElbow", "rightElbow",
        "leftWrist", "rightWrist",
        "leftHip", "rightHip",
        "leftKnee", "rightKnee",
        "leftAnkle", "rightAnkle",
    )

    fun capabilities(): Map<String, Any?> = mapOf(
        "maxSubjects" to 1,
        "poses" to true,
        "keypointNames" to keypointNames,
        "boxSources" to listOf("poseDerived"),
        "tracking" to false,
        // Extra diagnostic fields are ignored by the A parser.
        "modelName" to "mlkit-pose-detection",
        "modelVersion" to "18.0.0-beta5",
        "offline" to true,
    )

    fun error(
        code: String,
        retryable: Boolean? = null,
        detail: String? = null,
    ): Map<String, Any?> = buildMap {
        put("code", code)
        if (retryable != null) put("retryable", retryable)
        if (!detail.isNullOrBlank()) put("detail", detail.take(160))
    }

    fun state(
        sessionId: String,
        eventSeq: Int,
        emittedAtMs: Long,
        state: String,
        capabilities: Map<String, Any?>? = null,
        error: Map<String, Any?>? = null,
    ): Map<String, Any?> = buildMap {
        put("type", "vision.state")
        put("version", VERSION)
        put("sessionId", sessionId)
        put("eventSeq", eventSeq)
        put("emittedAtMs", emittedAtMs)
        put("state", state)
        if (capabilities != null) put("capabilities", capabilities)
        if (error != null) put("error", error)
    }

    fun geometry(
        sessionId: String,
        eventSeq: Int,
        emittedAtMs: Long,
        geometryId: Int,
        geometry: VisionGeometrySnapshot,
    ): Map<String, Any?> = buildMap {
        put("type", "vision.geometry")
        put("version", VERSION)
        put("sessionId", sessionId)
        put("eventSeq", eventSeq)
        put("emittedAtMs", emittedAtMs)
        put("geometryId", geometryId)
        put("lens", geometry.lens)
        put("aspectRatio", geometry.aspectRatio)
        put("analysisSizePx", geometry.analysisSizePx)
        put("analysisCropPx", geometry.analysisCropPx)
        put("rotationDegrees", geometry.rotationDegrees)
        put("space", "upright_crop_normalized")
        put("previewMirrored", geometry.previewMirrored)
        put("previewSizePx", geometry.previewSizePx)
        put("contentRectPx", geometry.contentRectPx)
        put("toPreviewPx", geometry.toPreviewPx)
    }

    fun result(
        sessionId: String,
        eventSeq: Int,
        emittedAtMs: Long,
        geometryId: Int,
        frameId: Int,
        frameReceivedAtMs: Long,
        completedAtMs: Long,
        capturedAtMs: Long? = null,
        status: String,
        subjects: List<Map<String, Any?>>? = null,
        inferenceMs: Double? = null,
        error: Map<String, Any?>? = null,
        debug: Map<String, Any?>? = null,
    ): Map<String, Any?> = buildMap {
        put("type", "vision.result")
        put("version", VERSION)
        put("sessionId", sessionId)
        put("eventSeq", eventSeq)
        put("emittedAtMs", emittedAtMs)
        put("geometryId", geometryId)
        put("frameId", frameId)
        put("frameReceivedAtMs", frameReceivedAtMs)
        put("completedAtMs", completedAtMs)
        if (capturedAtMs != null) put("capturedAtMs", capturedAtMs)
        put("status", status)
        if (subjects != null) put("subjects", subjects)
        if (inferenceMs != null) put("inferenceMs", inferenceMs.coerceAtLeast(0.0))
        if (error != null) put("error", error)
        if (debug != null) put("debug", debug)
    }
}

/** Wire representation of ML Kit points that passed the native validity test. */
internal fun poseResult(points: Map<String, Pair<Double, Double>>): Pair<String, List<Map<String, Any?>>> {
    val valid = VisionProtocol.keypointNames.mapNotNull { points[it] }
    if (valid.isEmpty()) return VisionProtocol.STATUS_OK to emptyList()
    val pointsPayload = VisionProtocol.keypointNames.map { name ->
        val point = points[name]
        if (point == null) mapOf("name" to name, "valid" to false)
        else mapOf("name" to name, "valid" to true, "x" to point.first, "y" to point.second)
    }
    val truncated = valid.any { (x, y) -> x !in 0.0..1.0 || y !in 0.0..1.0 }
    val subject = buildMap<String, Any?> {
        put("subjectId", "person-1")
        put("keypoints", pointsPayload)
        if (valid.size >= 2) {
            val margin = .04
            put("box", listOf(valid.minOf { it.first } - margin, valid.minOf { it.second } - margin,
                valid.maxOf { it.first } + margin, valid.maxOf { it.second } + margin))
            put("boxSource", "poseDerived")
        }
        if (truncated) put("qualityFlags", listOf("truncatedByCrop"))
    }
    val complete = valid.size == VisionProtocol.keypointNames.size && !truncated
    return (if (complete) VisionProtocol.STATUS_OK else VisionProtocol.STATUS_PARTIAL) to listOf(subject)
}

/** Main-thread serial publisher; eventSeq is per session. */
class VisionEventPublisher(
    private val sessionId: String,
    private val nowMs: () -> Long = { SystemClock.elapsedRealtime() },
) {
    private var eventSeq = 0

    private fun next() = ++eventSeq

    fun state(
        state: String,
        capabilities: Map<String, Any?>? = null,
        error: Map<String, Any?>? = null,
    ): Map<String, Any?> =
        VisionProtocol.state(sessionId, next(), nowMs(), state, capabilities, error)

    fun geometry(
        geometryId: Int,
        geometry: VisionGeometrySnapshot,
    ): Map<String, Any?> =
        VisionProtocol.geometry(sessionId, next(), nowMs(), geometryId, geometry)

    fun result(
        geometryId: Int,
        frameId: Int,
        frameReceivedAtMs: Long,
        completedAtMs: Long,
        capturedAtMs: Long? = null,
        status: String,
        subjects: List<Map<String, Any?>>? = null,
        inferenceMs: Double? = null,
        error: Map<String, Any?>? = null,
        debug: Map<String, Any?>? = null,
    ): Map<String, Any?> = VisionProtocol.result(
        sessionId = sessionId,
        eventSeq = next(),
        emittedAtMs = nowMs(),
        geometryId = geometryId,
        frameId = frameId,
        frameReceivedAtMs = frameReceivedAtMs,
        completedAtMs = completedAtMs,
        capturedAtMs = capturedAtMs,
        status = status,
        subjects = subjects,
        inferenceMs = inferenceMs,
        error = error,
        debug = debug,
    )
}
