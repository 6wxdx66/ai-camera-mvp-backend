package com.guangji.photoguide.shutter

data class ShutterDecision(
    val shouldCapture: Boolean,
    val reason: String,
    val stableMs: Long,
)

/**
 * 自动抓拍资格判断，对应手册第 9 周：
 * 分数 >= minScore、帧龄 <= maxFrameAgeMs、连续稳定 stableMs。
 *
 * 它只做“是否应该拍”的判断，不直接写文件；CameraController 负责
 * requestId 去重和串行拍照。倒计时/取消/会话切换由调用方在外部管理。
 */
@Deprecated(
    "W04.3b: legacy score-based gate, not connected to production. W10 rebuilds condition-based shutter gate.",
)
class ShutterGate(
    private val minScore: Int = 80,
    private val maxFrameAgeMs: Long = 300,
    private val stableMs: Long = 800,
) {
    private var stableSinceMs: Long? = null

    fun onFrame(
        score: Int?,
        frameAgeMs: Long,
        nowMs: Long,
    ): ShutterDecision {
        if (score == null || score < minScore || frameAgeMs > maxFrameAgeMs) {
            stableSinceMs = null
            return ShutterDecision(false, "not-eligible", 0)
        }
        val since = stableSinceMs ?: nowMs.also { stableSinceMs = it }
        val duration = (nowMs - since).coerceAtLeast(0)
        return if (duration >= stableMs) {
            ShutterDecision(true, "stable", duration)
        } else {
            ShutterDecision(false, "stabilizing", duration)
        }
    }

    fun reset() {
        stableSinceMs = null
    }
}
