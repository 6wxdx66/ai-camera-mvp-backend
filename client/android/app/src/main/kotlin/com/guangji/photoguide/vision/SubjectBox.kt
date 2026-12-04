package com.guangji.photoguide.vision

import kotlin.math.max
import kotlin.math.min

/**
 * 归一化主体框，坐标范围 0~1。
 *
 * 字段顺序与手册一致：left、top、right、bottom。
 * 旧 HTTP 接口的 x/y/w/h 在适配层转换成这个结构。
 */
data class SubjectBox(
    val trackId: Int = 0,
    val left: Float,
    val top: Float,
    val right: Float,
    val bottom: Float,
) {
    val width: Float get() = (right - left).coerceAtLeast(0f)
    val height: Float get() = (bottom - top).coerceAtLeast(0f)
    val area: Float get() = width * height
    val centerX: Float get() = (left + right) / 2f
    val centerY: Float get() = (top + bottom) / 2f

    fun normalized(): SubjectBox = copy(
        left = left.coerceIn(0f, 1f),
        top = top.coerceIn(0f, 1f),
        right = right.coerceIn(0f, 1f),
        bottom = bottom.coerceIn(0f, 1f),
    )

    fun iou(other: SubjectBox): Float {
        val x1 = max(left, other.left)
        val y1 = max(top, other.top)
        val x2 = min(right, other.right)
        val y2 = min(bottom, other.bottom)
        val intersection = max(0f, x2 - x1) * max(0f, y2 - y1)
        val union = area + other.area - intersection
        return if (union <= 0f) 0f else intersection / union
    }

    companion object {
        fun fromList(values: List<Float>, trackId: Int = 0): SubjectBox? {
            if (values.size != 4) return null
            val box = SubjectBox(trackId, values[0], values[1], values[2], values[3])
                .normalized()
            return if (box.width > 0f && box.height > 0f) box else null
        }
    }
}
