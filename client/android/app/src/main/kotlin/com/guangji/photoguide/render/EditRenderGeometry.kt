package com.guangji.photoguide.render

import kotlin.math.roundToInt

internal data class PixelSize(val width: Int, val height: Int)
internal data class PixelCrop(val left: Int, val top: Int, val width: Int, val height: Int)
internal data class RenderBorder(val side: Int, val bottom: Int)

enum class RenderCropPreset { original, square, fourThree, sixteenNine }

internal fun orientedSize(width: Int, height: Int, exif: Int): PixelSize =
    if (exif in 5..8) PixelSize(height, width) else PixelSize(width, height)

internal fun pixelCrop(
    crop: RenderCrop,
    source: PixelSize,
    preset: RenderCropPreset? = null,
    fullSource: PixelSize = source,
): PixelCrop {
    val (width, height) = source
    if (preset == null) {
        // Preserve the existing coordinate contract for legacy and free edits.
        val left = (crop.x * width).toInt().coerceIn(0, width - 1)
        val top = (crop.y * height).toInt().coerceIn(0, height - 1)
        val right = ((crop.x + crop.w) * width).toInt().coerceAtMost(width)
        val bottom = ((crop.y + crop.h) * height).toInt().coerceAtMost(height)
        if (right <= left || bottom <= top) {
            throw RenderException("INVALID_CROP", "crop resolves to empty rectangle")
        }
        return PixelCrop(left, top, right - left, bottom - top)
    }

    val aspect = when (preset) {
        RenderCropPreset.original -> fullSource.width.toDouble() / fullSource.height
        RenderCropPreset.square -> 1.0
        RenderCropPreset.fourThree -> if (fullSource.width >= fullSource.height) 4.0 / 3 else 3.0 / 4
        RenderCropPreset.sixteenNine -> if (fullSource.width >= fullSource.height) 16.0 / 9 else 9.0 / 16
    }
    val boxWidth = crop.w.toDouble() * width
    val boxHeight = crop.h.toDouble() * height
    val targetHeight = minOf(boxHeight, boxWidth / aspect, height.toDouble(), width / aspect)
    val cropWidth: Int
    val cropHeight: Int
    if (aspect >= 1) {
        cropWidth = (targetHeight * aspect).roundToInt().coerceIn(1, width)
        cropHeight = (cropWidth / aspect).roundToInt().coerceIn(1, height)
    } else {
        cropHeight = targetHeight.roundToInt().coerceIn(1, height)
        cropWidth = (cropHeight * aspect).roundToInt().coerceIn(1, width)
    }
    val left = ((crop.x.toDouble() + crop.w / 2.0) * width - cropWidth / 2.0)
        .roundToInt().coerceIn(0, width - cropWidth)
    val top = ((crop.y.toDouble() + crop.h / 2.0) * height - cropHeight / 2.0)
        .roundToInt().coerceIn(0, height - cropHeight)
    return PixelCrop(left, top, cropWidth, cropHeight)
}

internal fun renderBorder(filterId: String, cropWidth: Int, fullCropWidth: Int): RenderBorder {
    if (filterId != "instant") return RenderBorder(0, 0)
    val fullSide = (fullCropWidth * 0.035f).toInt().coerceAtLeast(12)
    val scale = cropWidth.toDouble() / fullCropWidth
    return RenderBorder(
        (fullSide * scale).roundToInt().coerceAtLeast(1),
        ((fullSide + fullSide / 2) * scale).roundToInt().coerceAtLeast(1),
    )
}
