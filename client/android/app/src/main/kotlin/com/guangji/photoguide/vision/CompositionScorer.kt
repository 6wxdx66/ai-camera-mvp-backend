package com.guangji.photoguide.vision

import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.sqrt

/** 构图目标点，通常是三分线交点。 */
data class CompositionTarget(
    val ruleId: String,
    val targetX: Float,
    val targetY: Float,
    val moveRight: String = "向右移动",
    val moveLeft: String = "向左移动",
    val moveUp: String = "向上移动",
    val moveDown: String = "向下移动",
    val hold: String = "保持不动",
)

data class CompositionParts(
    val position: Float,
    val margin: Float,
    val horizon: Float,
)

data class CompositionScore(
    val score: Int,
    val ruleId: String,
    val targetX: Float,
    val targetY: Float,
    val action: String,
    val parts: CompositionParts,
)

data class CompositionWeights(
    val position: Float = 0.60f,
    val margin: Float = 0.25f,
    val horizon: Float = 0.15f,
) {
    init {
        require(position >= 0f && margin >= 0f && horizon >= 0f)
        require(position + margin + horizon > 0f)
    }
}

/**
 * 构图评分。
 *
 * 手册公式：
 *   P = max(0, 1 - d / 0.35)
 *   M = min(最小边距 / 0.05, 1)
 *   H = max(0, 1 - |横滚角| / 12°)
 *   score = round(100 * (0.60P + 0.25M + 0.15H))
 *
 * 缺主体返回 null，避免空画面也有高分。
 */
@Deprecated("W04.3b: legacy composition-score experiment, not connected to production.")
object CompositionScorer {
    fun score(
        primary: SubjectBox?,
        target: CompositionTarget,
        rollDegrees: Float = 0f,
        weights: CompositionWeights = CompositionWeights(),
    ): CompositionScore? {
        val box = primary?.normalized() ?: return null
        if (box.width <= 0f || box.height <= 0f) return null

        val dx = box.centerX - target.targetX
        val dy = box.centerY - target.targetY
        val distance = sqrt(dx * dx + dy * dy)
        val position = (1f - distance / 0.35f).coerceIn(0f, 1f)

        val minMargin = listOf(
            box.left,
            1f - box.right,
            box.top,
            1f - box.bottom,
        ).minOrNull() ?: 0f
        val margin = (minMargin / 0.05f).coerceIn(0f, 1f)

        val horizon = (1f - abs(rollDegrees) / 12f).coerceIn(0f, 1f)
        val totalWeight = weights.position + weights.margin + weights.horizon
        val weighted = (
            weights.position * position +
                weights.margin * margin +
                weights.horizon * horizon
            ) / totalWeight
        val score = (weighted * 100f).roundToInt().coerceIn(0, 100)

        val action = when {
            abs(dx) < 0.03f && abs(dy) < 0.03f -> target.hold
            abs(dx) >= abs(dy) -> if (dx > 0f) target.moveLeft else target.moveRight
            dy > 0f -> target.moveUp
            else -> target.moveDown
        }

        return CompositionScore(
            score = score,
            ruleId = target.ruleId,
            targetX = target.targetX,
            targetY = target.targetY,
            action = action,
            parts = CompositionParts(
                position = position,
                margin = margin,
                horizon = horizon,
            ),
        )
    }
}
