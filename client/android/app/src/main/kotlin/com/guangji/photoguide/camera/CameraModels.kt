package com.guangji.photoguide.camera

data class RectData(
    val x: Float,
    val y: Float,
    val w: Float,
    val h: Float,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "x" to x,
        "y" to y,
        "w" to w,
        "h" to h,
    )
}

data class CameraStartConfig(
    val lens: String = "back",
    /** -1 表示让原生读取当前 Display 的 rotation。 */
    val targetRotation: Int = -1,
    val aspectRatio: String = "4:3",
    val analysisWidth: Int = 640,
    val analysisHeight: Int = 480,
)

data class CameraCapabilities(
    val sessionId: String,
    val aspectRatio: String,
    val viewWidth: Int,
    val viewHeight: Int,
    val contentRect: RectData,
    val cropRect: RectData,
    val sourceWidth: Int,
    val sourceHeight: Int,
    val rotationDegrees: Int,
    val previewMirrored: Boolean,
    val jpegMirrored: Boolean,
    val hasFlash: Boolean,
    val minZoom: Float,
    val maxZoom: Float,
    val exposureMin: Int,
    val exposureMax: Int,
    val previewWidth: Int,
    val previewHeight: Int,
    val captureWidth: Int,
    val captureHeight: Int,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "sessionId" to sessionId,
        "aspectRatio" to aspectRatio,
        "viewSizePx" to mapOf("width" to viewWidth, "height" to viewHeight),
        "contentRect" to contentRect.toMap(),
        "cropRect" to cropRect.toMap(),
        "cropSpace" to "normalized_capture",
        "sourceWidth" to sourceWidth,
        "sourceHeight" to sourceHeight,
        "rotationDegrees" to rotationDegrees,
        "previewMirrored" to previewMirrored,
        "jpegMirrored" to jpegMirrored,
        "hasFlash" to hasFlash,
        "minZoom" to minZoom,
        "maxZoom" to maxZoom,
        "exposureMin" to exposureMin,
        "exposureMax" to exposureMax,
        "previewWidth" to previewWidth,
        "previewHeight" to previewHeight,
        "captureWidth" to captureWidth,
        "captureHeight" to captureHeight,
    )
}
