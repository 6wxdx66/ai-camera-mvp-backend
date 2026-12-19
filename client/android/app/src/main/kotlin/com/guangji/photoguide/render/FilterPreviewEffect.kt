package com.guangji.photoguide.render

import android.annotation.SuppressLint
import android.content.Context
import androidx.camera.core.CameraEffect
import androidx.core.util.Consumer
import java.util.concurrent.Executor

/**
 * 只作用于 Preview 的实时 LUT 效果。
 *
 * CameraX 把 Preview 输出交给 LutPreviewProcessor，处理后再送给 PreviewView。
 * ImageCapture 不在 target 内，所以保存的仍是原片；配方通过快门快照回传。
 */
@SuppressLint("RestrictedApi")
class FilterPreviewEffect private constructor(
    private val processor: LutPreviewProcessor,
    executor: Executor,
    onError: Consumer<Throwable>,
) : CameraEffect(CameraEffect.PREVIEW, executor, processor, onError) {
    fun updateRecipe(recipe: FilterRecipe, callback: (Result<FilterRecipe>) -> Unit) = processor.updateRecipe(recipe, callback)
    fun lastRecipe(): FilterRecipe = processor.lastRecipe()
    fun close(onClosed: () -> Unit = {}) = processor.close(onClosed)
    fun lastFrameNanos(): Long = processor.lastFrameNanos
    fun performance(): Map<String,Any?> = processor.performance

    companion object {
        fun create(
            context: Context,
            initialRecipe: FilterRecipe,
            onFirstFrame: () -> Unit = {},
            onError: (Throwable) -> Unit = {},
        ): FilterPreviewEffect {
            val processor = LutPreviewProcessor(context.applicationContext, initialRecipe, onError, onFirstFrame)
            return FilterPreviewEffect(
                processor = processor,
                executor = processor.executor,
                onError = Consumer { error -> onError(error) },
            )
        }
    }
}
