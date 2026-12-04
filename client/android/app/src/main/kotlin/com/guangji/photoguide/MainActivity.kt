package com.guangji.photoguide

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import com.guangji.photoguide.camera.CameraBridge
import com.guangji.photoguide.camera.CameraPreviewFactory

class MainActivity : FlutterActivity() {
    private var cameraBridge: CameraBridge? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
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
        cameraBridge?.dispose()
        cameraBridge = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onDestroy() {
        cameraBridge?.dispose()
        cameraBridge = null
        super.onDestroy()
    }
}
