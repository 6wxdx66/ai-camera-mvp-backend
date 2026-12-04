package com.guangji.photoguide.vision

import kotlin.math.abs
import kotlin.math.max

/** 人脸与邻近背景的平均亮度，0~255。 */
data class LightingSample(
    val face: Float,
    val leftCheek: Float,
    val rightCheek: Float,
    val eye: Float,
    val forehead: Float,
    val background: Float,
)

data class LightingResult(
    val type: String,
    val confidence: Float,
    val message: String,
)

/**
 * 光线判断：逆光、侧光、顶光。
 *
 * 这只是规则层，输入必须来自真实的区域采样；没有可靠采样时返回 null，
 * 不能仅凭整帧亮度猜“逆光”。
 */
object LightingJudge {
    fun judge(
        sample: LightingSample,
        minConfidence: Float = 0.45f,
    ): LightingResult? {
        val face = sample.face.coerceIn(0f, 255f)
        val background = sample.background.coerceIn(0f, 255f)

        val backlightDelta = background - face
        if (backlightDelta > 28f) {
            val confidence = (backlightDelta / 90f).coerceIn(0f, 1f)
            if (confidence >= minConfidence) {
                return LightingResult(
                    type = "backlight",
                    confidence = confidence,
                    message = "当前逆光：背景比人脸亮，请让模特面向光源。",
                )
            }
        }

        val sideDelta = abs(sample.leftCheek - sample.rightCheek)
        if (sideDelta > 18f) {
            val confidence = (sideDelta / 80f).coerceIn(0f, 1f)
            if (confidence >= minConfidence) {
                return LightingResult(
                    type = "side",
                    confidence = confidence,
                    message = "当前侧光：脸两侧明暗差较大，可转向光源让光线更均匀。",
                )
            }
        }

        val topDelta = sample.forehead - max(sample.leftCheek, sample.rightCheek)
        if (topDelta > 20f) {
            val confidence = (topDelta / 80f).coerceIn(0f, 1f)
            if (confidence >= minConfidence) {
                return LightingResult(
                    type = "top",
                    confidence = confidence,
                    message = "当前疑似顶光：额头亮、脸颊暗，建议换到窗边侧光。",
                )
            }
        }

        return null
    }
}
