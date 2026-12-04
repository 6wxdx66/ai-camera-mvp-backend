package com.guangji.photoguide.camera

import android.os.SystemClock
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy

/**
 * 只保留最新帧的轻量分析器。
 *
 * 第一版只算整帧亮度和对比度，场景/主体由后续 TFLite 模型补充。
 * ImageProxy 必须在 finally 里关闭，否则预览会很快卡死。
 */
class FrameAnalyzer(
    private val intervalMs: Long = 500L,
    private val onFrame: (Map<String, Any?>) -> Unit,
) : ImageAnalysis.Analyzer {
    private var lastEmitMs = 0L

    override fun analyze(image: ImageProxy) {
        try {
            val now = SystemClock.elapsedRealtime()
            if (now - lastEmitMs < intervalMs) return
            lastEmitMs = now

            val plane = image.planes.firstOrNull() ?: return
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
            if (count == 0) return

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
                    "score" to null,
                    "timestampMs" to now,
                ),
            )
        } finally {
            image.close()
        }
    }
}
