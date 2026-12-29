package com.guangji.photoguide

import android.content.Intent
import android.content.pm.ApplicationInfo
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import com.guangji.photoguide.camera.CameraBridge
import com.guangji.photoguide.camera.CameraPreviewFactory

class MainActivity : FlutterActivity() {
    private var cameraBridge: CameraBridge? = null
    private var debugDocumentExport: DebugVisionDocumentExport? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            debugDocumentExport = DebugVisionDocumentExport(
                this, flutterEngine.dartExecutor.binaryMessenger,
            )
        }
        val bridge = CameraBridge(
            activity = this,
            messenger = flutterEngine.dartExecutor.binaryMessenger,
            lifecycleOwner = this,
        )
        cameraBridge = bridge
        flutterEngine.platformViewsController.registry.registerViewFactory(
            CameraPreviewFactory.VIEW_TYPE,
            CameraPreviewFactory(bridge),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        debugDocumentExport?.dispose()
        debugDocumentExport = null
        cameraBridge?.dispose()
        cameraBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        debugDocumentExport?.dispose()
        debugDocumentExport = null
        cameraBridge?.dispose()
        cameraBridge = null
        super.onDestroy()
    }

    @Deprecated("Used by the Storage Access Framework document picker")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (debugDocumentExport?.consumeResult(requestCode, resultCode, data) == true) return
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
    }
}
