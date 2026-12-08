package com.guangji.photoguide.vision

data class NormalizedPoint(
    val x: Float,
    val y: Float,
)

/** 裁切区域，使用 0~1 归一化坐标。 */
data class CropRect(
    val left: Float = 0f,
    val top: Float = 0f,
    val width: Float = 1f,
    val height: Float = 1f,
)

/**
 * 把预览/显示坐标映射到“转正、裁切后”的标准画面坐标。
 *
 * 顺序：
 *   1. 预览点 -> 0~1
 *   2. 套用裁切区域
 *   3. 按 rotationDegrees 转正
 *   4. 可选显示镜像
 *
 * 分析/构图使用未镜像坐标；镜像只应在显示层做。
 */
object CoordinateMapper {
    fun map(
        viewX: Float,
        viewY: Float,
        viewWidth: Float,
        viewHeight: Float,
        crop: CropRect = CropRect(),
        rotationDegrees: Int = 0,
        mirror: Boolean = false,
    ): NormalizedPoint? {
        if (viewWidth <= 0f || viewHeight <= 0f) return null
        return mapNormalized(
            x = (viewX / viewWidth).coerceIn(0f, 1f),
            y = (viewY / viewHeight).coerceIn(0f, 1f),
            crop = crop,
            rotationDegrees = rotationDegrees,
            mirror = mirror,
        )
    }

    fun mapNormalized(
        x: Float,
        y: Float,
        crop: CropRect = CropRect(),
        rotationDegrees: Int = 0,
        mirror: Boolean = false,
    ): NormalizedPoint {
        var nx = crop.left + x.coerceIn(0f, 1f) * crop.width
        var ny = crop.top + y.coerceIn(0f, 1f) * crop.height

        when (((rotationDegrees % 360) + 360) % 360) {
            90 -> {
                val oldX = nx
                nx = ny
                ny = 1f - oldX
            }
            180 -> {
                nx = 1f - nx
                ny = 1f - ny
            }
            270 -> {
                val oldX = nx
                nx = 1f - ny
                ny = oldX
            }
        }

        if (mirror) nx = 1f - nx
        return NormalizedPoint(nx.coerceIn(0f, 1f), ny.coerceIn(0f, 1f))
    }
}
