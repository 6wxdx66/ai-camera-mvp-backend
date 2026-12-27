package com.guangji.photoguide.camera

import android.app.Activity
import android.os.Handler
import android.os.Looper
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import com.guangji.photoguide.render.FilterCatalog
import com.guangji.photoguide.render.FilterRecipe
import com.guangji.photoguide.render.PhotoRenderer
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Flutter <-> CameraX 的桥。
 *
 * 方法：
 *   start(config) -> 能力表
 *   stop()
 *   capture(requestId) -> 原片路径/尺寸
 *   setControls(zoom/exposure/flash/focusX/focusY)
 *   setFilter(recipe)
 *   renderPhoto(inputPath, recipe) -> 成片路径
 *
 * 事件：
 *   EventChannel 发送帧亮度/时间戳，后续可扩展场景、主体、构图和光影事件。
 */
class CameraBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
    lifecycleOwner: LifecycleOwner,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private companion object {
        // MethodChannel handlers run on the Android main thread.
        val startupCleanup = StartupRenderCleanupGate()
    }
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, "guangji/camera")
    private val eventChannel = EventChannel(messenger, "guangji/camera/events")
    private var eventSink: EventChannel.EventSink? = null
    private var pendingFilterRecovery: Map<String, Any?>? = null
    private var filterRecipe: FilterRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
    private val captureRecipes = mutableMapOf<String, FilterRecipe>()
    private val capturePreviewFlags = mutableMapOf<String, Boolean>()
    private var filterApplySequence = 0
    private val renderExecutor=java.util.concurrent.Executors.newSingleThreadExecutor()
    private val editPreviewGeneration=java.util.concurrent.atomic.AtomicLong()
    private val exportExecutor=java.util.concurrent.Executors.newSingleThreadExecutor()
    private val thumbnailExecutor=java.util.concurrent.Executors.newSingleThreadExecutor()
    private val resourceExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val captureSequences = mutableMapOf<String, Int>()
    private val captureDiagnostics = mutableMapOf<String, Map<String, Any?>>()
    private val debugEnabled get() = activity.applicationInfo.flags and
        android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0

    private val controller = CameraController(
        context = activity.applicationContext,
        lifecycleOwner = lifecycleOwner,
        onFrame = { event ->
            val deliver = Runnable {
                // Recovery can finish before Dart attaches its event listener.
                if ((event["filterPreviewUnavailable"] == true || event["previewRecovered"] == true) && eventSink == null) {
                    pendingFilterRecovery = event
                }
                eventSink?.success(event)
            }
            // VisionRuntime publishes on the main thread; keep its geometry/result order.
            if ((event["type"] as? String)?.startsWith("vision.") == true &&
                Looper.myLooper() == Looper.getMainLooper()
            ) {
                deliver.run()
            } else {
                mainHandler.post(deliver)
            }
        },
    )

    init {
        methodChannel.setMethodCallHandler(this)
        eventChannel.setStreamHandler(this)
    }

    fun attachPreview(view: PreviewView?) {
        controller.attachPreview(view)
    }

    fun detachPreview(view: PreviewView) { controller.detachPreview(view) }

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "claimStartupRenderCleanup" -> startupCleanup.claim { result.success(it) }
            "finishStartupRenderCleanup" -> {
                startupCleanup.finish()
                result.success(null)
            }
            "start" -> start(call, result)
            "stop" -> {
                controller.stop {
                    pendingFilterRecovery = null
                    captureRecipes.clear()
                    capturePreviewFlags.clear()
                    captureSequences.clear()
                    captureDiagnostics.clear()
                    result.success(null)
                }
            }
            "capture" -> capture(call, result)
            "setControls" -> setControls(call, result)
            "captureVisionCalibration" -> if (!debugEnabled) result.notImplemented() else {
                controller.requestVisionCalibration(
                    call.argument<String>("sessionId"), call.argument<Int>("geometryId"),
                ) { pair ->
                    if (pair == null) result.error("CALIBRATION_FRAME_UNAVAILABLE", null, null)
                    else result.success(pair)
                }
            }
            "validateVisionCalibration" -> if (!debugEnabled) result.notImplemented() else {
                result.success(controller.visionCalibrationMatches(
                    call.argument<String>("sessionId"), call.argument<Int>("geometryId"),
                    call.argument<Int>("displayRotationDegrees"),
                ))
            }
            "setFilter" -> setFilter(call, result)
            "getDiagnostics" -> result.success(if (debugEnabled) controller.diagnostics() +
                mapOf("applySequence" to filterApplySequence, "lastValid" to controller.lastFilterRecipe().toMap()) else emptyMap<String, Any>())
            "getFilterCapabilities" -> resourceExecutor.execute {
                try {
                    val catalog = FilterCatalog.capabilities(activity.applicationContext)
                    mainHandler.post {
                        filterRecipe = controller.lastFilterRecipe()
                        result.success(catalog.map { info -> info + mapOf("previewSupported" to
                            (info["id"] == FilterCatalog.ORIGINAL ||
                                (info["previewSupported"] == true && controller.isFilterPreviewActive()))) })
                    }
                } catch (error: Exception) { mainHandler.post {
                    result.error("FILTER_RESOURCE_CHECK_FAILED", error.message, null)
                } }
            }
            "exportPhoto" -> {
                val args=call.arguments as? Map<*,*> ?: emptyMap<String,Any>()
                exportExecutor.execute {
                    try {
                        val output=com.guangji.photoguide.render.GalleryExporter.export(activity.applicationContext,
                            args["requestId"]?.toString().orEmpty(),args["path"]?.toString().orEmpty(),args["kind"] as? String)
                        mainHandler.post { result.success(output) }
                    } catch(error: Throwable) { mainHandler.post {
                        result.error(if(error is SecurityException && android.os.Build.VERSION.SDK_INT<29 && error.message=="STORAGE_PERMISSION_REQUIRED") "STORAGE_PERMISSION_REQUIRED" else "EXPORT_FAILED",error.message,null)
                    } }
                }
            }
            "getRenderCapabilities" -> result.success(com.guangji.photoguide.render.RenderCapabilities.toMap())
            "renderPhoto" -> {
                val args=call.arguments as? Map<*,*> ?: emptyMap<String,Any>()
                if(com.guangji.photoguide.render.RenderOptions.isCombinedCall(args)) {
                    val preview=args["preview"]==true
                    val generation=if(preview)editPreviewGeneration.incrementAndGet() else 0
                    renderExecutor.execute {
                        try {
                            if(preview && generation!=editPreviewGeneration.get())throw com.guangji.photoguide.render.RenderException("RENDER_CANCELLED","preview superseded")
                            val options=com.guangji.photoguide.render.RenderOptions.fromCall(args)
                            val output=com.guangji.photoguide.render.CombinedRenderer.renderCombined(activity.applicationContext,args["inputPath"]?.toString().orEmpty(),options,if(args["preview"]==true)1024 else 0)
                            if(preview && generation!=editPreviewGeneration.get()) {
                                val path=output["renderedPath"] as? String
                                if(path!=null && java.io.File(path).canonicalPath.startsWith(activity.cacheDir.canonicalPath+java.io.File.separator+"edit_preview_"))java.io.File(path).delete()
                                throw com.guangji.photoguide.render.RenderException("RENDER_CANCELLED","preview superseded")
                            }
                            mainHandler.post { result.success(output+mapOf("requestId" to args["requestId"])) }
                        } catch(error: Throwable) {
                            mainHandler.post { result.error(if(error is com.guangji.photoguide.render.RenderException)error.code else if(error is OutOfMemoryError || error.message?.contains("INSUFFICIENT_RENDER_MEMORY")==true)"OUT_OF_MEMORY" else if(error is java.io.IOException)"OUTPUT_WRITE_FAILED" else "RENDER_FAILED",error.message,mapOf("success" to false,"renderVersion" to 2,"renderId" to args["renderId"],"originalPath" to args["inputPath"],"renderedPath" to null,"inputUntouched" to true)) }
                        }
                    }
                } else renderPhoto(call,result)
            }
            "createThumbnail" -> {
                val args=call.arguments as? Map<*,*> ?: emptyMap<String,Any>()
                thumbnailExecutor.execute {
                    try {
                        val path=com.guangji.photoguide.render.PhotoThumbnails.create(activity.applicationContext,args["inputPath"]?.toString().orEmpty(),args["key"]?.toString().orEmpty())
                        mainHandler.post { result.success(path) }
                    } catch(error: Throwable) { mainHandler.post { result.error("THUMBNAIL_FAILED",error.message,null) } }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun start(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val config = CameraStartConfig(
            lens = args["lens"]?.toString() ?: "back",
            targetRotation = (args["targetRotation"] as? Number)?.toInt() ?: -1,
            aspectRatio = args["aspectRatio"]?.toString() ?: "4:3",
        )
        controller.start(config) { outcome ->
            outcome.fold(
                onSuccess = { result.success(it.toMap() + mapOf("previewFirstFrame" to true,
                    "filterRecipe" to controller.lastFilterRecipe().toMap(),
                    "filterPreviewUnavailable" to (controller.diagnostics()["effectsDisabled"] == true))) },
                onFailure = {
                    result.error(
                        "CAMERA_START_FAILED",
                        it.message ?: "start failed",
                        null,
                    )
                },
            )
        }
    }

    private fun capture(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val requestId = args["requestId"]?.toString()
        if (requestId.isNullOrBlank()) {
            result.error("BAD_REQUEST", "requestId is required", null)
            return
        }
        val recipeAtShutter = captureRecipes.getOrPut(requestId) { controller.lastFilterRecipe() }
        val previewAppliedAtShutter = capturePreviewFlags.getOrPut(requestId) {
            controller.isFilterPreviewActive() &&
                recipeAtShutter.id != FilterCatalog.ORIGINAL
        }
        val sequence = captureSequences.getOrPut(requestId) { filterApplySequence }
        val diagnostics = captureDiagnostics.getOrPut(requestId) { controller.diagnostics() + mapOf("applySequence" to sequence) }
        controller.capture(requestId) { outcome ->
            outcome.fold(
                onSuccess = { payload ->
                    val enriched = payload.mapValues { it.value as Any? }.toMutableMap()
                    enriched["recipeId"] = recipeAtShutter.id
                    enriched["recipeVersion"] = recipeAtShutter.version
                    enriched["strength"] = recipeAtShutter.strength
                    enriched["filterRecipe"] = recipeAtShutter.toMap()
                    enriched["filterAppliedToPreview"] = previewAppliedAtShutter
                    enriched["filterAppliedToCapture"] = false
                    enriched["originalPath"] = payload["path"]
                    enriched["renderedPath"] = null
                    enriched["applySequence"] = sequence
                    if (debugEnabled) enriched["diagnosticsAtCapture"] = diagnostics
                    result.success(enriched)
                },
                onFailure = {
                    result.error("CAPTURE_FAILED", it.message ?: "capture failed", null)
                },
            )
        }
    }

    private fun setFilter(call: MethodCall, result: MethodChannel.Result) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val rawId = args["id"]?.toString() ?: FilterCatalog.ORIGINAL
        val info = FilterCatalog.find(rawId)
        fun fail(code: String, reason: String, preserved: Boolean = true) {
            result.error(code, reason, mapOf("lastValid" to controller.lastFilterRecipe().toMap(),
                "preservedLastValid" to preserved, "sessionId" to controller.activeSessionId(),
                "applySequence" to filterApplySequence, "reason" to reason))
        }
        if (info == null) { fail("UNKNOWN_FILTER", "unknown filter id: $rawId"); return }
        val strength = (args["strength"] as? Number)?.toFloat()
            ?: (args["intensity"] as? Number)?.toFloat() ?: info.defaultStrength
        if (!strength.isFinite() || strength !in 0f..1f) {
            fail("INVALID_STRENGTH", "strength must be finite and in 0..1"); return
        }
        val expectedSession = controller.activeSessionId()
        resourceExecutor.execute {
            val ready = try { FilterCatalog.isReady(activity.applicationContext, info) } catch (_: Exception) { false }
            mainHandler.post {
                if (expectedSession != controller.activeSessionId()) {
                    fail("SESSION_INVALIDATED", "session changed during resource verification", false)
                } else if (!ready || !info.previewSupported) {
                    fail("FILTER_NOT_READY", "LUT or thumbnail missing or checksum mismatch: ${info.id}")
                } else {
                    val lastValid = controller.lastFilterRecipe()
                    controller.setFilter(FilterCatalog.recipeFor(info.id, strength)) { outcome ->
                        outcome.fold(onSuccess = { applied ->
                            filterRecipe = applied
                            filterApplySequence++
                            result.success(applied.toMap() + mapOf("applied" to true,
                                "previewApplied" to (applied.id != FilterCatalog.ORIGINAL && controller.isFilterPreviewActive()),
                                "applySequence" to filterApplySequence, "sessionId" to controller.activeSessionId(),
                                "lastValid" to lastValid.toMap()))
                        }, onFailure = { error ->
                            val code = error.message?.substringBefore(':') ?: "FILTER_APPLY_FAILED"
                            fail(code, error.message ?: "filter application failed",
                                code != "SESSION_INVALIDATED" && !code.startsWith("GL_"))
                        })
                    }
                }
            }
        }
    }

    private fun setControls(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        controller.setControls(args) { outcome ->
            outcome.fold(
                onSuccess = { result.success(it) },
                onFailure = {
                    result.error("CONTROL_FAILED", it.message ?: "control failed", null)
                },
            )
        }
    }

    private fun renderPhoto(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val inputPath = args["inputPath"]?.toString()
        if (inputPath.isNullOrBlank()) {
            result.error("BAD_REQUEST", "inputPath is required", null)
            return
        }
        val recipe = args["recipe"] as? Map<*,*>
        if(recipe==null) { result.error("RECIPE_REQUIRED","frozen recipe required",null);return }
        renderExecutor.execute {
            try {
                val rendered = PhotoRenderer.render(
                    activity.applicationContext,
                    inputPath,
                    recipe,
                )
                mainHandler.post { result.success(rendered + mapOf("requestId" to args["requestId"]?.toString().orEmpty())) }
            } catch (exception: Throwable) {
                mainHandler.post {
                    result.error("RENDER_FAILED", exception.message ?: "render failed or insufficient memory", null)
                }
            }
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        pendingFilterRecovery?.let { events?.success(it) }
        pendingFilterRecovery = null
        // Resubscribe: send the current vision state and geometry with fresh eventSeq.
        controller.visionSnapshot().forEach { events?.success(it) }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    fun dispose() {
        controller.dispose()
        resourceExecutor.shutdown()
        renderExecutor.shutdown();exportExecutor.shutdown();thumbnailExecutor.shutdown()
        pendingFilterRecovery = null
        eventSink = null
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
    }
}
