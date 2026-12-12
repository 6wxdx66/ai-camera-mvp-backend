package com.guangji.photoguide.camera

import android.os.SystemClock
import androidx.camera.core.ExperimentalGetImage
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import com.guangji.photoguide.vision.FaceSubjectDetector
import com.guangji.photoguide.vision.SubjectDetection

/**
 * 只保留最新帧的轻量分析器。
 *
 * 先算整帧亮度/对比度，再用 ML Kit 检测人脸；没有 detector 时退化为
 * 纯亮度分析（桌面/单测/旧设备）。ImageProxy 只能关闭一次：
 * 有 detector 时由 detector 在回调结束后关闭，否则在 finally 关闭。
 */
class FrameAnalyzer(
    private val detector: FaceSubjectDetector? = null,
    private val intervalMs: Long = 500L,
    private val mirrorHorizontally: Boolean = false,
    private val onFrame: (Map<String, Any?>) -> Unit,
) : ImageAnalysis.Analyzer {
    private var lastEmitMs = 0L

    @ExperimentalGetImage
    override fun analyze(image: ImageProxy) {
        val now = SystemClock.elapsedRealtime()
        if (now - lastEmitMs < intervalMs) {
            image.close()
            return
        }
        lastEmitMs = now

        val base = try {
            frameBase(image, now)
        } catch (exception: Exception) {
            image.close()
            return
        }
        if (base == null) {
            image.close()
            return
        }

        val activeDetector = detector
        if (activeDetector == null) {
            try {
                onFrame(base)
            } finally {
                image.close()
            }
            return
        }

        try {
            activeDetector.detect(image) { detections ->
                onFrame(
                    base + mapOf(
                        "subjects" to detections.mapIndexed { index, detection ->
                            subjectMap(index + 1, detection)
                        },
                    ),
                )
            }
        } catch (exception: Exception) {
            image.close()
            onFrame(base)
        }
    }

    private fun frameBase(image: ImageProxy, now: Long): Map<String, Any?>? {
        val plane = image.planes.firstOrNull() ?: return null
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
        if (count == 0) return null

        return mapOf(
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
        )
    }

    private fun subjectMap(trackId: Int, detection: SubjectDetection): Map<String, Any?> {
        val left = if (mirrorHorizontally) 1f - detection.box.right else detection.box.left
        val right = if (mirrorHorizontally) 1f - detection.box.left else detection.box.right
        fun eyeX(value: Float): Double = if (mirrorHorizontally) {
            (1f - value).toDouble()
        } else {
            value.toDouble()
        }
        return mapOf(
            "trackId" to trackId,
            "left" to left.toDouble(),
            "top" to detection.box.top.toDouble(),
            "right" to right.toDouble(),
            "bottom" to detection.box.bottom.toDouble(),
            "confidence" to detection.confidence.toDouble(),
            "leftEye" to detection.leftEye?.let {
                mapOf("x" to eyeX(it.x), "y" to it.y.toDouble())
            },
            "rightEye" to detection.rightEye?.let {
                mapOf("x" to eyeX(it.x), "y" to it.y.toDouble())
            },
        )
    }
}
