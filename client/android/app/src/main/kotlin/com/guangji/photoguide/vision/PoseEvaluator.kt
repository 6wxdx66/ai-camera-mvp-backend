package com.guangji.photoguide.vision

import kotlin.math.acos
import kotlin.math.sqrt

data class PosePoint(
    val x: Float,
    val y: Float,
    val visibility: Float = 1f,
)

data class PoseLandmarks(
    val leftShoulder: PosePoint? = null,
    val rightShoulder: PosePoint? = null,
    val leftElbow: PosePoint? = null,
    val rightElbow: PosePoint? = null,
    val leftWrist: PosePoint? = null,
    val rightWrist: PosePoint? = null,
)

data class PoseTemplate(
    val id: String,
    val minVisibility: Float = 0.5f,
    val minElbowAngle: Float = 60f,
    val maxElbowAngle: Float = 160f,
    val wristAboveShoulder: Boolean? = null,
)

data class PoseResult(
    val templateId: String,
    val matched: Boolean,
    val side: String,
    val elbowAngle: Float?,
    val wristDeltaY: Float?,
    val reason: String,
)

/**
 * 姿势模板基线：肩—肘—腕夹角 + 手腕相对肩的高度。
 * 关键点不可见时返回 null，调用方应暂停该动作判断。
 */
object PoseEvaluator {
    fun evaluate(
        template: PoseTemplate,
        landmarks: PoseLandmarks,
    ): PoseResult? {
        val left = evaluateSide(
            template,
            shoulder = landmarks.leftShoulder,
            elbow = landmarks.leftElbow,
            wrist = landmarks.leftWrist,
            side = "left",
        )
        val right = evaluateSide(
            template,
            shoulder = landmarks.rightShoulder,
            elbow = landmarks.rightElbow,
            wrist = landmarks.rightWrist,
            side = "right",
        )
        val results = listOfNotNull(left, right)
        return results.firstOrNull { it.matched } ?: results.firstOrNull()
    }

    private fun evaluateSide(
        template: PoseTemplate,
        shoulder: PosePoint?,
        elbow: PosePoint?,
        wrist: PosePoint?,
        side: String,
    ): PoseResult? {
        if (shoulder == null || elbow == null || wrist == null) return null
        if (minOf(shoulder.visibility, elbow.visibility, wrist.visibility) < template.minVisibility) {
            return null
        }

        val angle = elbowAngle(shoulder, elbow, wrist) ?: return null
        val wristDeltaY = wrist.y - shoulder.y
        val angleOk = angle in template.minElbowAngle..template.maxElbowAngle
        val heightOk = template.wristAboveShoulder?.let {
            if (it) wristDeltaY < 0f else wristDeltaY > 0f
        } ?: true
        val matched = angleOk && heightOk
        val reason = when {
            !angleOk -> "肘角 ${angle.toInt()}° 不在 ${template.minElbowAngle.toInt()}°~${template.maxElbowAngle.toInt()}°"
            !heightOk -> "手腕高度不符合模板"
            else -> "匹配"
        }

        return PoseResult(
            templateId = template.id,
            matched = matched,
            side = side,
            elbowAngle = angle,
            wristDeltaY = wristDeltaY,
            reason = reason,
        )
    }

    private fun elbowAngle(
        shoulder: PosePoint,
        elbow: PosePoint,
        wrist: PosePoint,
    ): Float? {
        val ax = shoulder.x - elbow.x
        val ay = shoulder.y - elbow.y
        val bx = wrist.x - elbow.x
        val by = wrist.y - elbow.y
        val magA = sqrt(ax * ax + ay * ay)
        val magB = sqrt(bx * bx + by * by)
        if (magA <= 0.0001f || magB <= 0.0001f) return null
        val cosine = ((ax * bx + ay * by) / (magA * magB)).coerceIn(-1f, 1f)
        return Math.toDegrees(acos(cosine).toDouble()).toFloat()
    }
}
