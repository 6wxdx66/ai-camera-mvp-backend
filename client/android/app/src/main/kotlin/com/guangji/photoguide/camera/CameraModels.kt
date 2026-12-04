package com.guangji.photoguide.camera

data class CameraStartConfig(
    val lens: String = "back",
    val targetRotation: Int = 0,
    val analysisWidth: Int = 640,
    val analysisHeight: Int = 480,
)

data class CameraCapabilities(
    val sessionId: String,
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
