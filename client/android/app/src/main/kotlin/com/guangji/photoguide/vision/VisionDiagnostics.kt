package com.guangji.photoguide.vision

/** Raw ML Kit point before the W05 0.5 validity gate. Coordinates are input-Bitmap pixels. */
internal data class RawVisionPoint(
    val name: String,
    val present: Boolean,
    val positionX: Double?,
    val positionY: Double?,
    val inFrameLikelihood: Double?,
)

/**
 * W05 production validity and W06 Debug diagnostics share one policy.
 *
 * Production coordinates remain unmirrored upright-crop normalized. Debug
 * points preserve low-likelihood and out-of-frame coordinates, while missing
 * or non-finite values stay null. No value is synthesized.
 */
internal object VisionPointPolicy {
    const val MIN_IN_FRAME_LIKELIHOOD = 0.5
    const val STATE_VALID = "valid"
    const val STATE_BELOW_THRESHOLD = "belowThreshold"
    const val STATE_MISSING = "missing"
    const val STATE_INVALID_POSITION = "invalidPosition"

    fun pointState(point: RawVisionPoint): String {
        if (!point.present) return STATE_MISSING
        if (!positionFinite(point)) return STATE_INVALID_POSITION
        val likelihood = point.inFrameLikelihood
        return if (likelihood != null && likelihood >= MIN_IN_FRAME_LIKELIHOOD) {
            STATE_VALID
        } else {
            STATE_BELOW_THRESHOLD
        }
    }

    fun validPoints(
        points: List<RawVisionPoint>,
        imageWidth: Int,
        imageHeight: Int,
    ): Map<String, Pair<Double, Double>> {
        if (imageWidth <= 0 || imageHeight <= 0) return emptyMap()
        val result = LinkedHashMap<String, Pair<Double, Double>>()
        for (point in points) {
            if (pointState(point) != STATE_VALID) continue
            val x = point.positionX ?: continue
            val y = point.positionY ?: continue
            result[point.name] = (x / imageWidth) to (y / imageHeight)
        }
        return result
    }

    /** Debug-only payload. Every mapped name is present, including missing points. */
    fun debugObject(
        points: List<RawVisionPoint>,
        imageWidth: Int,
        imageHeight: Int,
    ): Map<String, Any?> = mapOf("points" to debugPoints(points, imageWidth, imageHeight))

    fun debugObjectIf(
        enabled: Boolean,
        points: List<RawVisionPoint>,
        imageWidth: Int,
        imageHeight: Int,
    ): Map<String, Any?>? = if (enabled) debugObject(points, imageWidth, imageHeight) else null

    fun debugPoints(
        points: List<RawVisionPoint>,
        imageWidth: Int,
        imageHeight: Int,
    ): List<Map<String, Any?>> {
        val canNormalize = imageWidth > 0 && imageHeight > 0
        return points.map { point ->
            val state = pointState(point)
            val finitePosition = positionFinite(point)
            val x = if (canNormalize && finitePosition) {
                point.positionX?.div(imageWidth.toDouble())
            } else null
            val y = if (canNormalize && finitePosition) {
                point.positionY?.div(imageHeight.toDouble())
            } else null
            val likelihood = if (point.present) {
                point.inFrameLikelihood?.takeIf { it.isFinite() }
            } else null
            mapOf(
                "name" to point.name,
                "valid" to (state == STATE_VALID),
                "x" to x,
                "y" to y,
                "inFrameLikelihood" to likelihood,
                "pointState" to state,
            )
        }
    }

    private fun positionFinite(point: RawVisionPoint): Boolean {
        val x = point.positionX
        val y = point.positionY
        return point.present && x != null && y != null && x.isFinite() && y.isFinite()
    }
}
