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
    private val mainHandler = Handler(Looper.getMainLooper())
    private val methodChannel = MethodChannel(messenger, "guangji/camera")
    private val eventChannel = EventChannel(messenger, "guangji/camera/events")
    private var eventSink: EventChannel.EventSink? = null
    private var pendingFilterRecovery: Map<String, Any?>? = null
    private var filterRecipe: FilterRecipe = FilterCatalog.recipeFor(FilterCatalog.ORIGINAL)
    private val captureRecipes = mutableMapOf<String, FilterRecipe>()
    private val capturePreviewFlags = mutableMapOf<String, Boolean>()
    private var filterApplySequence = 0

    private val controller = CameraController(
        context = activity.applicationContext,
        lifecycleOwner = lifecycleOwner,
        onFrame = { event ->
            mainHandler.post {
                // Recovery can finish before Dart attaches its event listener.
                if (event["filterPreviewUnavailable"] == true && eventSink == null) {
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

    override fun onMethodCall(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        when (call.method) {
            "start" -> start(call, result)
            "stop" -> {
                controller.stop()
                pendingFilterRecovery = null
                captureRecipes.clear()
                capturePreviewFlags.clear()
                result.success(null)
            }
            "capture" -> capture(call, result)
            "setControls" -> setControls(call, result)
            "setFilter" -> setFilter(call, result)
            "getFilterCapabilities" -> {
                filterRecipe = controller.lastFilterRecipe()
                result.success(FilterCatalog.capabilities(activity.applicationContext).map { info ->
                    info + mapOf("previewSupported" to (info["id"] == FilterCatalog.ORIGINAL ||
                        (info["previewSupported"] == true && controller.isFilterPreviewActive())))
                })
            }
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
                onSuccess = { result.success(it.toMap()) },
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
                    result.success(enriched)
                },
                onFailure = {
                    result.error("CAPTURE_FAILED", it.message ?: "capture failed", null)
                },
            )
        }
    }

    private fun setFilter(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val args = call.arguments as? Map<*, *> ?: emptyMap<String, Any>()
        val rawId = args["id"]?.toString() ?: FilterCatalog.ORIGINAL
        val info = FilterCatalog.find(rawId)
        filterRecipe = controller.lastFilterRecipe()
        val failureDetails = mapOf(
            "lastValid" to filterRecipe.toMap(),
            "preservedLastValid" to true,
        )
        if (info == null) {
            result.error("UNKNOWN_FILTER", "unknown filter id: $rawId", failureDetails)
            return
        }
        val strength = (args["strength"] as? Number)?.toFloat()
            ?: (args["intensity"] as? Number)?.toFloat()
            ?: info.defaultStrength
        if (!strength.isFinite()) {
            result.error("INVALID_STRENGTH", "strength must be finite", failureDetails)
            return
        }
        if (!FilterCatalog.isReady(activity.applicationContext, info) ||
            !info.previewSupported) {
            result.error(
                "FILTER_NOT_READY",
                "filter resources are not ready: ${info.id}",
                failureDetails,
            )
            return
        }
        val target = FilterCatalog.recipeFor(info.id, strength)
        val lastValid = filterRecipe
        controller.setFilter(target) { outcome ->
            outcome.fold(
                onSuccess = { applied ->
                    filterRecipe = applied
                    filterApplySequence++
                    result.success(
                        applied.toMap() + mapOf(
                            "applied" to true,
                            "previewApplied" to (applied.id != FilterCatalog.ORIGINAL),
                            "applySequence" to filterApplySequence,
                            "lastValid" to lastValid.toMap(),
                        ),
                    )
                },
                onFailure = { error ->
                    result.error(
                        "FILTER_APPLY_FAILED",
                        error.message ?: "filter pipeline is not active",
                        mapOf(
                            "lastValid" to lastValid.toMap(),
                            "preservedLastValid" to true,
                        ),
                    )
                },
            )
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
        val recipe = (args["recipe"] as? Map<*, *>) ?: filterRecipe.toMap()
        Thread {
            try {
                val rendered = PhotoRenderer.render(
                    activity.applicationContext,
                    inputPath,
                    recipe,
                )
                mainHandler.post { result.success(rendered) }
            } catch (exception: Exception) {
                mainHandler.post {
                    result.error("RENDER_FAILED", exception.message ?: "render failed", null)
                }
            }
        }.start()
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
        pendingFilterRecovery = null
        eventSink = null
        methodChannel.setMethodCallHandler(null)
        eventChannel.setStreamHandler(null)
    }
}
