package com.guangji.photoguide.camera

import android.os.SystemClock
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy

/**
 * 只保留最新帧的轻量分析器。
 *
 * 旧 frame 事件继续按 500 ms 左右上报亮度/亮度极差；W05 视觉帧以独立
 * visionIntervalMs 交给 VisionRuntime，由它复制 Bitmap 后异步推理。
 * ImageProxy 必须在 finally 里关闭，且 VisionRuntime 不能在返回后继续持有它。
 */
class FrameAnalyzer(
    private val intervalMs: Long = 500L,
    private val onFrame: (Map<String, Any?>) -> Unit,
    private val visionIntervalMs: Long = 150L,
    private val onVisionFrame: ((ImageProxy) -> Unit)? = null,
) : ImageAnalysis.Analyzer {
    private var lastEmitMs = 0L
    private var lastVisionMs = 0L

    override fun analyze(image: ImageProxy) {
        try {
            val now = SystemClock.elapsedRealtime()
            val emitBrightness = now - lastEmitMs >= intervalMs
            val emitVision = onVisionFrame != null && now - lastVisionMs >= visionIntervalMs
            if (!emitBrightness && !emitVision) return

            if (emitBrightness) {
                lastEmitMs = now
                val plane = image.planes.firstOrNull()
                if (plane != null) {
                    val buffer = plane.buffer
                    val rowStride = plane.rowStride
                    val pixelStride = plane.pixelStride
                    var sum = 0L
                    var count = 0
                    var minValue = 255
                    var maxValue = 0

                    var row = 0
                    while (row < image.height) {
                        val rowOffset = row * rowStride
                        var col = 0
                        while (col < image.width) {
                            val index = rowOffset + col * pixelStride
                            if (index < buffer.limit()) {
                                val value = buffer.get(index).toInt() and 0xFF
                                sum += value
                                count++
                                if (value < minValue) minValue = value
                                if (value > maxValue) maxValue = value
                            }
                            col += 8
                        }
                        row += 8
                    }
                    if (count > 0) {
                        onFrame(
                            mapOf(
                                "type" to "frame",
                                "source" to "camera",
                                "brightness" to (sum / count).toInt(),
                                "contrast" to (maxValue - minValue),
                                "width" to image.width,
                                "height" to image.height,
                                "scene" to "unknown",
                                "subjects" to emptyList<Map<String, Any>>(),
                                "timestampMs" to now,
                            ),
                        )
                    }
                }
            }

            if (emitVision) {
                lastVisionMs = now
                try {
                    onVisionFrame?.invoke(image)
                } catch (_: Throwable) {
                    // 视觉失败不能阻塞亮度/预览；由 VisionRuntime 自己报告可恢复错误。
                }
            }
        } finally {
            image.close()
        }
    }
}
