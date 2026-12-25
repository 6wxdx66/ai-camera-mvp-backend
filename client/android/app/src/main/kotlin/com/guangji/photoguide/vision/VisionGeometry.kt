package com.guangji.photoguide.vision

import java.util.Locale
import kotlin.math.max

/**
 * W05.0 分析帧几何：upright_crop_normalized → PreviewView 物理像素。
 *
 * analysisSize 是 CameraX 缓冲区；analysisCrop 是缓冲区内半开区间；
 * rotation 是裁切后转正的顺时针角度。模型输入已是 upright crop，
 * 因此这里的矩阵只需叠加 PreviewView 的 FILL_CENTER 与显示镜像。
 */
data class VisionGeometrySnapshot(
    val lens: String,
    val aspectRatio: String,
    val analysisWidth: Int,
    val analysisHeight: Int,
    val cropLeft: Int,
    val cropTop: Int,
    val cropRight: Int,
    val cropBottom: Int,
    val rotationDegrees: Int,
    val previewMirrored: Boolean,
    val previewWidth: Int,
    val previewHeight: Int,
    val toPreviewPx: List<Double>,
    val signature: String,
    val geometryId: Int = 0,
) {
    val analysisSizePx: List<Int> get() = listOf(analysisWidth, analysisHeight)
    val analysisCropPx: List<Int> get() = listOf(cropLeft, cropTop, cropRight, cropBottom)
    val previewSizePx: List<Int> get() = listOf(previewWidth, previewHeight)
    val contentRectPx: List<Double> get() = listOf(0.0, 0.0, previewWidth.toDouble(), previewHeight.toDouble())
}

object VisionGeometryCalculator {
    /**
     * @param rotationDegrees CameraX ImageInfo.rotationDegrees；只接受 0/90/180/270。
     * @param zoomRatio 进入签名，zoom 变化会获得新的 geometryId；矩阵本身由当前 crop/视图计算。
     */
    fun fromAnalysis(
        lens: String,
        aspectRatio: String,
        analysisWidth: Int,
        analysisHeight: Int,
        cropLeft: Int,
        cropTop: Int,
        cropRight: Int,
        cropBottom: Int,
        rotationDegrees: Int,
        previewWidth: Int,
        previewHeight: Int,
        previewMirrored: Boolean,
        zoomRatio: Float? = null,
    ): VisionGeometrySnapshot? {
        if (analysisWidth <= 0 || analysisHeight <= 0 ||
            previewWidth <= 0 || previewHeight <= 0
        ) return null
        if (cropLeft < 0 || cropTop < 0 || cropRight > analysisWidth ||
            cropBottom > analysisHeight || cropRight <= cropLeft ||
            cropBottom <= cropTop
        ) return null
        val rotation = ((rotationDegrees % 360) + 360) % 360
        if (rotation !in listOf(0, 90, 180, 270)) return null
        val cropWidth = cropRight - cropLeft
        val cropHeight = cropBottom - cropTop
        val uprightWidth = if (rotation == 90 || rotation == 270) cropHeight else cropWidth
        val uprightHeight = if (rotation == 90 || rotation == 270) cropWidth else cropHeight

        val scale = max(
            previewWidth.toFloat() / uprightWidth,
            previewHeight.toFloat() / uprightHeight,
        )
        val tx = (previewWidth - uprightWidth * scale) / 2f
        val ty = (previewHeight - uprightHeight * scale) / 2f
        val m00 = (if (previewMirrored) -uprightWidth else uprightWidth) * scale
        val m02 = if (previewMirrored) previewWidth - tx else tx
        val matrix = listOf(
            m00.toDouble(), 0.0, m02.toDouble(),
            0.0, (uprightHeight * scale).toDouble(), ty.toDouble(),
            0.0, 0.0, 1.0,
        )
        val zoom = zoomRatio?.let { String.format(Locale.US, "%.3f", it) } ?: "unknown"
        val signature = listOf(
            lens, aspectRatio, analysisWidth, analysisHeight,
            cropLeft, cropTop, cropRight, cropBottom, rotation,
            previewWidth, previewHeight, previewMirrored, zoom,
        ).joinToString("|")
        return VisionGeometrySnapshot(
            lens = lens,
            aspectRatio = aspectRatio,
            analysisWidth = analysisWidth,
            analysisHeight = analysisHeight,
            cropLeft = cropLeft,
            cropTop = cropTop,
            cropRight = cropRight,
            cropBottom = cropBottom,
            rotationDegrees = rotation,
            previewMirrored = previewMirrored,
            previewWidth = previewWidth,
            previewHeight = previewHeight,
            toPreviewPx = matrix,
            signature = signature,
        )
    }
}
