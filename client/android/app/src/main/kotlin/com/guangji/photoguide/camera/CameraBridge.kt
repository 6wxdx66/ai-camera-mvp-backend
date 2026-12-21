package com.guangji.photoguide.camera

import android.app.Activity
import android.os.Handler
import android.os.Looper
import androidx.camera.view.PreviewView
import androidx.lifecycle.LifecycleOwner
import com.guangji.photoguide.render.FilterCatalog
import com.guangji.photoguide.render.FilterRecipe
import com.guangji.photoguide.render.PhotoRenderer
import com.guangji.photoguide.render.RenderCapabilities
import com.guangji.photoguide.render.RenderException
import com.guangji.photoguide.render.RenderOptions
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Flutter <-> CameraX 的桥。
 *
 * 方法：
 *   start(config) -> 能力表
 *   stop()
 *   capture(requestId) -> 原片路径/尺寸
 *   setControls(zoom/exposure/flash/focusX/focusY)
 *   setFilter(recipe)
 *   getRenderCapabilities() -> W03.3 组合渲染参数范围/顺序
 *   renderPhoto(inputPath, recipe[, crop/exposureEv/contrast/saturation/warmth/outputPath]) -> 成片路径
 *
 * 事件：
 *   EventChannel 发送帧亮度/时间戳，后续可扩展场景、主体、构图和光影事件。
 */
class CameraBridge(
    private val activity: Activity,
    messenger: BinaryMessenger,
    lifecycleOwner: LifecycleOwner,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, "guangji/camera")
    private val eventChannel = EventChannel(messenger, "guangji/camera/events")
    private var eventSink: EventChannel.EventSink? = null
    private var pendingFilterRecovery: Map<String, Any?>? = null
    private var filterRecipe: FilterRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
    private val captureRecipes = mutableMapOf<String, FilterRecipe>()
    private val capturePreviewFlags = mutableMapOf<String, Boolean>()
    private var filterApplySequence = 0
    private val resourceExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()
    private val captureSequences = mutableMapOf<String, Int>()
    private val captureDiagnostics = mutableMapOf<String, Map<String, Any?>>()
    private val debugEnabled get() = activity.applicationInfo.flags and
        android.content.pm.ApplicationInfo.FLAG_DEBUGGABLE != 0

    private val controller = CameraController(
        context = activity.applicationContext,
        lifecycleOwner = lifecycleOwner,
        onFrame = { event ->
            mainHandler.post {
                // Recovery can finish before Dart attaches its event listener.
                if ((event["filterPreviewUnavailable"] == true || event["previewRecovered"] == true) && eventSink == null) {
                    pendingFilterRecovery = event
                }
                eventSink?.success(event)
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
            "getRenderCapabilities" -> result.success(RenderCapabilities.toMap())
            "renderPhoto" -> renderPhoto(call, result)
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
            val details = renderFailureDetails(null, args, "BAD_REQUEST", "inputPath is required", null)
            result.error("BAD_REQUEST", "inputPath is required", details)
            return
        }
        val combined = RenderOptions.isCombinedCall(args)
        val renderId = (args["renderId"]?.toString()
            ?: (args["recipe"] as? Map<*, *>)?.get("renderId")?.toString())
            ?.takeIf { it.isNotBlank() }
        Thread {
            if (combined) {
                val localRenderId = renderId ?: "render_${System.currentTimeMillis()}"
                try {
                    val options = RenderOptions.fromCall(args)
                    val rendered = PhotoRenderer.renderCombined(
                        activity.applicationContext,
                        inputPath,
                        options,
                    )
                    mainHandler.post { result.success(rendered) }
                } catch (exception: Exception) {
                    val code = if (exception is RenderException) exception.code else "RENDER_FAILED"
                    val message = exception.message ?: "render failed"
                    mainHandler.post {
                        result.error(
                            code,
                            message,
                            renderFailureDetails(inputPath, args, code, message, localRenderId),
                        )
                    }
                }
            } else {
                try {
                    val recipe = (args["recipe"] as? Map<*, *>) ?: filterRecipe.toMap()
                    val rendered = PhotoRenderer.render(
                        activity.applicationContext,
                        inputPath,
                        recipe,
                    )
                    mainHandler.post { result.success(rendered) }
                } catch (exception: Exception) {
                    val code = if (exception is RenderException) exception.code else "RENDER_FAILED"
                    val message = exception.message ?: "render failed"
                    mainHandler.post {
                        result.error(
                            code,
                            message,
                            renderFailureDetails(inputPath, args, code, message, renderId),
                        )
                    }
                }
            }
        }.start()
    }

    private fun renderFailureDetails(
        inputPath: String?,
        args: Map<*, *>,
        code: String,
        message: String,
        renderId: String?,
    ): Map<String, Any?> {
        val recipe = args["recipe"] as? Map<*, *>
        val requestedOutput = args["outputPath"]?.toString()
            ?: recipe?.get("outputPath")?.toString()
        val preserved = requestedOutput
            ?.takeIf { it.isNotBlank() }
            ?.let { File(it) }
            ?.takeIf { it.isFile }
            ?.takeIf { inputPath == null || it.canonicalFile != File(inputPath).canonicalFile }
            ?.absolutePath
        return mapOf(
            "success" to false,
            "errorCode" to code,
            "message" to message,
            "renderVersion" to if (RenderOptions.isCombinedCall(args)) RenderCapabilities.VERSION else 1,
            "renderId" to renderId,
            "originalPath" to inputPath?.let { File(it).absolutePath },
            "renderedPath" to null,
            "preservedRenderedPath" to preserved,
            "preservedOldOutput" to (preserved != null),
            "inputUntouched" to true,
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        eventSink = events
        pendingFilterRecovery?.let { events?.success(it) }
        pendingFilterRecovery = null
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
    }

    fun dispose() {
        controller.dispose()
        resourceExecutor.shutdown()
        pendingFilterRecovery = null
        eventSink = null
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
    }
}
