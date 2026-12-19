package com.guangji.photoguide.camera

import android.content.Context
import android.view.View
import android.view.ViewGroup
import androidx.camera.view.PreviewView
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

/** Flutter 的 AndroidView 里承载 CameraX PreviewView。 */
class CameraPreviewView(
    context: Context,
    private val bridge: CameraBridge,
) : PlatformView {
    private val previewView = PreviewView(context).apply {
        implementationMode = PreviewView.ImplementationMode.COMPATIBLE
        scaleType = PreviewView.ScaleType.FILL_CENTER
        layoutParams = ViewGroup.LayoutParams(
            ViewGroup.LayoutParams.MATCH_PARENT,
            ViewGroup.LayoutParams.MATCH_PARENT,
        )
    }

    init {
        bridge.attachPreview(previewView)
    }

    override fun getView(): View = previewView

    override fun dispose() {
        bridge.detachPreview(previewView)
    }
}

class CameraPreviewFactory(
    private val bridge: CameraBridge,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(
        context: Context,
        viewId: Int,
        args: Any?,
    ): PlatformView = CameraPreviewView(context, bridge)

    companion object {
        const val VIEW_TYPE = "guangji/camera_preview"
    }
}
