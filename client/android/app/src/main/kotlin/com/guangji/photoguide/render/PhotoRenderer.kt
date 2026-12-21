package com.guangji.photoguide.render

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Matrix
import android.graphics.Paint
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileOutputStream
import kotlin.math.pow

/**
 * 静态照片渲染。
 *
 * 新滤镜走 .cube 3D LUT（CPU 基线）；旧配方仍走 ColorMatrix。
 * 实时预览在 FilterPreviewEffect.kt，不在这里。
 */
object PhotoRenderer {
    /**
     * W03.3 组合渲染：EXIF 转正 → 归一化裁剪 → 曝光/对比度/饱和度/暖度 →
     * 3D LUT（强度混合）→ 拍立得白边 → JPEG。
     *
     * 输入原片只读；输出总是独立文件。指定 outputPath 时先写同目录临时文件，
     * 成功后整体替换；失败时旧成片与输入都不动。
     */
    fun renderCombined(
        context: Context,
        inputPath: String,
        options: RenderOptions,
    ): Map<String, Any> {
        val input = File(inputPath)
        if (!input.isFile) {
            throw RenderException("INPUT_NOT_FOUND", "input file does not exist")
        }
        val info = FilterCatalog.find(options.filterId)
            ?: throw RenderException("UNKNOWN_FILTER", "unknown filter id: ${options.filterId}")
        if (!FilterCatalog.isReady(context, info)) {
            throw RenderException("FILTER_NOT_READY", "LUT resource is not ready: ${info.id}")
        }
        val crop = options.crop.validated()
        val live = java.util.IdentityHashMap<Bitmap, Boolean>()
        fun keep(bitmap: Bitmap): Bitmap {
            live[bitmap] = true
            return bitmap
        }
        fun release(bitmap: Bitmap) {
            if (live.remove(bitmap) == true && !bitmap.isRecycled) bitmap.recycle()
        }
        try {
            val decoded = keep(
                BitmapFactory.decodeFile(input.absolutePath)
                    ?: throw RenderException("DECODE_FAILED", "cannot decode input JPEG"),
            )
            val exifOrientation = readExifOrientation(input)
            val exifApplied = exifOrientation in 1..8 && exifOrientation != ExifInterface.ORIENTATION_NORMAL
            val orientedRaw = applyExif(decoded, input)
            val oriented = if (orientedRaw !== decoded) {
                release(decoded)
                keep(orientedRaw)
            } else {
                decoded
            }
            val sourceWidth = oriented.width
            val sourceHeight = oriented.height
            val cropped = cropBitmap(oriented, crop)
            val croppedFinal = if (cropped !== oriented) {
                release(oriented)
                keep(cropped)
            } else {
                oriented
            }
            val cropWidth = croppedFinal.width
            val cropHeight = croppedFinal.height
            val lut = if (info.lut == null) {
                null
            } else {
                try {
                    Lut3D.load(context, info.lut)
                } catch (_: Exception) {
                    throw RenderException("LUT_LOAD_FAILED", "cannot load LUT: ${info.id}")
                }
            }
            val graded = keep(grade(croppedFinal, options, lut))
            release(croppedFinal)
            val finalBitmap = if (info.id == "instant") {
                val bordered = keep(addInstantBorder(graded))
                release(graded)
                bordered
            } else {
                graded
            }
            val renderId = options.renderId?.takeIf { it.isNotBlank() }
                ?: "render_${System.currentTimeMillis()}"
            val outputPlan = resolveOutput(context, input, options, renderId)
            val output = outputPlan.first
            val replacedExisting = outputPlan.second
            val temp = File(output.parentFile, ".render_${System.nanoTime()}.tmp")
            var moved = false
            try {
                FileOutputStream(temp).use { stream ->
                    if (!finalBitmap.compress(Bitmap.CompressFormat.JPEG, 92, stream)) {
                        throw RenderException("ENCODE_FAILED", "JPEG encode failed")
                    }
                }
                if (!temp.renameTo(output)) {
                    throw RenderException(
                        "OUTPUT_WRITE_FAILED",
                        "could not atomically replace output: ${output.absolutePath}",
                    )
                }
                moved = true
            } finally {
                if (!moved && temp.exists()) temp.delete()
            }
            val outputWidth = finalBitmap.width
            val outputHeight = finalBitmap.height
            return mapOf(
                "success" to true,
                "renderVersion" to RenderCapabilities.VERSION,
                "renderId" to renderId,
                "originalPath" to input.absolutePath,
                "renderedPath" to output.absolutePath,
                "path" to output.absolutePath,
                "width" to outputWidth,
                "height" to outputHeight,
                "filterId" to info.id,
                "recipeId" to info.id,
                "version" to info.version,
                "strength" to if (info.id == FilterCatalog.ORIGINAL) 0f else options.strength,
                "lutApplied" to (lut != null && options.strength > 0f),
                "lutSize" to info.lutSize,
                "lutSha256" to info.lutSha256,
                "exposureEv" to options.exposureEv,
                "contrast" to options.contrast,
                "saturation" to options.saturation,
                "warmth" to options.warmth,
                "crop" to crop.toMap(),
                "cropSpace" to "normalized_oriented",
                "cropWidth" to cropWidth,
                "cropHeight" to cropHeight,
                "sourceOrientedWidth" to sourceWidth,
                "sourceOrientedHeight" to sourceHeight,
                "exifOrientation" to exifOrientation,
                "exifApplied" to exifApplied,
                "outputExifOrientation" to 1,
                "order" to RenderCapabilities.order,
                "preservedOriginal" to true,
                "inputUntouched" to true,
                "replacedExistingOutput" to replacedExisting,
                "renderMode" to "combined",
            )
        } finally {
            live.keys.forEach { if (!it.isRecycled) it.recycle() }
            live.clear()
        }
    }

    fun render(
        context: Context,
        inputPath: String,
        recipeMap: Map<*, *>?,
    ): Map<String, Any> {
        val parsed = FilterRecipe.fromMap(recipeMap)
        val known = FilterCatalog.find(parsed.id)
        val recipe = if (parsed.lut == null && parsed.id != FilterCatalog.ORIGINAL && known != null) {
            FilterCatalog.recipeFor(known.id, parsed.strength)
        } else {
            parsed
        }
        val input = File(inputPath)
        require(input.isFile) { "INPUT_NOT_FOUND" }

        val decoded = BitmapFactory.decodeFile(input.absolutePath)
            ?: throw IllegalArgumentException("DECODE_FAILED")
        val oriented = applyExif(decoded, input)

        var outputBitmap = if (recipe.lut != null) {
            applyLut(oriented, recipe, context)
        } else {
            val matrixBitmap = Bitmap.createBitmap(
                oriented.width,
                oriented.height,
                Bitmap.Config.ARGB_8888,
            )
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                colorFilter = ColorMatrixColorFilter(buildColorMatrix(recipe))
            }
            Canvas(matrixBitmap).drawBitmap(oriented, 0f, 0f, paint)
            matrixBitmap
        }

        if (recipe.id == "instant") {
            val source = outputBitmap
            val bordered = addInstantBorder(source)
            if (source !== oriented) source.recycle()
            outputBitmap = bordered
        }

        val renderDir = File(context.filesDir, "renders").apply { mkdirs() }
        val output = File(
            renderDir,
            "${safe(recipe.id)}_${System.currentTimeMillis()}.jpg",
        )
        val outputWidth = outputBitmap.width
        val outputHeight = outputBitmap.height
        FileOutputStream(output).use {
            outputBitmap.compress(Bitmap.CompressFormat.JPEG, 92, it)
        }

        if (outputBitmap !== oriented) outputBitmap.recycle()
        if (oriented !== decoded) oriented.recycle()
        decoded.recycle()

        return mapOf(
            "path" to output.absolutePath,
            "recipeId" to recipe.id,
            "version" to recipe.version,
            "strength" to recipe.strength,
            "lutApplied" to (recipe.lut != null),
            "width" to outputWidth,
            "height" to outputHeight,
        )
    }

    private fun cropBitmap(
        source: Bitmap,
        crop: RenderCrop,
    ): Bitmap {
        val width = source.width
        val height = source.height
        val left = (crop.x * width).toInt().coerceIn(0, width - 1)
        val top = (crop.y * height).toInt().coerceIn(0, height - 1)
        val right = ((crop.x + crop.w) * width).toInt().coerceIn(left + 1, width)
        val bottom = ((crop.y + crop.h) * height).toInt().coerceIn(top + 1, height)
        if (right - left < 1 || bottom - top < 1) {
            throw RenderException("INVALID_CROP", "crop resolves to empty rectangle")
        }
        if (left == 0 && top == 0 && right == width && bottom == height) return source
        return Bitmap.createBitmap(source, left, top, right - left, bottom - top)
    }

    private fun grade(
        source: Bitmap,
        options: RenderOptions,
        lut: Lut3D?,
    ): Bitmap {
        val width = source.width
        val height = source.height
        val pixels = IntArray(width * height)
        source.getPixels(pixels, 0, width, 0, 0, width, height)
        val gain = 2f.pow(options.exposureEv)
        val contrast = options.contrast
        val saturation = options.saturation
        val warmthShift = options.warmth * (18f / 255f)
        val lutStrength = if (lut == null) 0f else options.strength.coerceIn(0f, 1f)
        for (i in pixels.indices) {
            val color = pixels[i]
            var r = ((color shr 16) and 0xFF) / 255f
            var g = ((color shr 8) and 0xFF) / 255f
            var b = (color and 0xFF) / 255f

            // sRGB-encoded 8-bit domain; each stage clamped to [0,1].
            r = (r * gain).coerceIn(0f, 1f)
            g = (g * gain).coerceIn(0f, 1f)
            b = (b * gain).coerceIn(0f, 1f)

            r = ((r - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)
            g = ((g - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)
            b = ((b - 0.5f) * contrast + 0.5f).coerceIn(0f, 1f)

            val luma = 0.299f * r + 0.587f * g + 0.114f * b
            r = (luma + (r - luma) * saturation).coerceIn(0f, 1f)
            g = (luma + (g - luma) * saturation).coerceIn(0f, 1f)
            b = (luma + (b - luma) * saturation).coerceIn(0f, 1f)

            r = (r + warmthShift).coerceIn(0f, 1f)
            b = (b - warmthShift).coerceIn(0f, 1f)

            if (lut != null && lutStrength > 0f) {
                val out = lut.apply(r, g, b)
                r = (r + (out[0] - r) * lutStrength).coerceIn(0f, 1f)
                g = (g + (out[1] - g) * lutStrength).coerceIn(0f, 1f)
                b = (b + (out[2] - b) * lutStrength).coerceIn(0f, 1f)
            }
            pixels[i] = (color and 0xFF000000.toInt()) or
                ((r * 255f + 0.5f).toInt() shl 16) or
                ((g * 255f + 0.5f).toInt() shl 8) or
                (b * 255f + 0.5f).toInt()
        }
        val result = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        result.setPixels(pixels, 0, width, 0, 0, width, height)
        return result
    }

    private fun resolveOutput(
        context: Context,
        input: File,
        options: RenderOptions,
        renderId: String,
    ): Pair<File, Boolean> {
        val requested = options.outputPath?.trim()?.takeIf { it.isNotEmpty() }?.let { File(it) }
        if (requested != null) {
            if (requested.canonicalFile == input.canonicalFile) {
                throw RenderException(
                    "OUTPUT_EQUALS_ORIGINAL",
                    "outputPath must not be the original input file",
                )
            }
            if (requested.isDirectory) {
                throw RenderException("OUTPUT_WRITE_FAILED", "outputPath is a directory")
            }
            val parent = requested.parentFile
                ?: throw RenderException("OUTPUT_WRITE_FAILED", "outputPath has no parent directory")
            if (!parent.exists() && !parent.mkdirs()) {
                throw RenderException("OUTPUT_WRITE_FAILED", "cannot create output directory")
            }
            return requested to requested.isFile
        }
        val renderDir = File(context.filesDir, "renders")
        if (!renderDir.exists() && !renderDir.mkdirs()) {
            throw RenderException("OUTPUT_WRITE_FAILED", "cannot create renders directory")
        }
        val safeId = renderId.replace(Regex("[^A-Za-z0-9_-]"), "_").take(64)
        var candidate = File(renderDir, "${safeId}.jpg")
        var index = 1
        while (candidate.exists()) {
            candidate = File(renderDir, "${safeId}_${index}.jpg")
            index++
        }
        return candidate to false
    }

    private fun applyLut(
        bitmap: Bitmap,
        recipe: FilterRecipe,
        context: Context,
    ): Bitmap {
        val lutPath = recipe.lut ?: return bitmap
        val lut = try {
            Lut3D.load(context, lutPath)
        } catch (_: Exception) {
            return bitmap
        }
        val width = bitmap.width
        val height = bitmap.height
        val pixels = IntArray(width * height)
        bitmap.getPixels(pixels, 0, width, 0, 0, width, height)
        val strength = recipe.strength.coerceIn(0f, 1f)
        for (i in pixels.indices) {
            val color = pixels[i]
            val r = ((color shr 16) and 0xFF) / 255f
            val g = ((color shr 8) and 0xFF) / 255f
            val b = (color and 0xFF) / 255f
            val out = lut.apply(r, g, b)
            val nr = (r + (out[0] - r) * strength)
            val ng = (g + (out[1] - g) * strength)
            val nb = (b + (out[2] - b) * strength)
            pixels[i] = (color and 0xFF000000.toInt()) or
                ((nr.coerceIn(0f, 1f) * 255f + 0.5f).toInt() shl 16) or
                ((ng.coerceIn(0f, 1f) * 255f + 0.5f).toInt() shl 8) or
                ((nb.coerceIn(0f, 1f) * 255f + 0.5f).toInt())
        }
        val result = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        result.setPixels(pixels, 0, width, 0, 0, width, height)
        return result
    }

    private fun addInstantBorder(source: Bitmap): Bitmap {
        val border = (source.width * 0.035f).toInt().coerceAtLeast(12)
        val output = Bitmap.createBitmap(
            source.width + border * 2,
            source.height + border * 2 + border / 2,
            Bitmap.Config.ARGB_8888,
        )
        val canvas = Canvas(output)
        canvas.drawColor(android.graphics.Color.rgb(250, 247, 238))
        canvas.drawBitmap(source, border.toFloat(), border.toFloat(), null)
        return output
    }

    private fun readExifOrientation(file: File): Int =
        ExifInterface(file.absolutePath).getAttributeInt(
            ExifInterface.TAG_ORIENTATION,
            ExifInterface.ORIENTATION_UNDEFINED,
        )

    private fun applyExif(bitmap: Bitmap, file: File): Bitmap {
        val orientation = readExifOrientation(file).let {
            if (it in 1..8) it else ExifInterface.ORIENTATION_NORMAL
        }
        val matrix = Matrix()
        when (orientation) {
            ExifInterface.ORIENTATION_ROTATE_90 -> matrix.postRotate(90f)
            ExifInterface.ORIENTATION_ROTATE_180 -> matrix.postRotate(180f)
            ExifInterface.ORIENTATION_ROTATE_270 -> matrix.postRotate(270f)
            ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.postScale(-1f, 1f)
            ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.postScale(1f, -1f)
            ExifInterface.ORIENTATION_TRANSPOSE -> {
                matrix.postRotate(90f)
                matrix.postScale(-1f, 1f)
            }
            ExifInterface.ORIENTATION_TRANSVERSE -> {
                matrix.postRotate(270f)
                matrix.postScale(-1f, 1f)
            }
        }
        if (matrix.isIdentity) return bitmap
        return Bitmap.createBitmap(
            bitmap,
            0,
            0,
            bitmap.width,
            bitmap.height,
            matrix,
            true,
        )
    }

    private fun buildColorMatrix(recipe: FilterRecipe): ColorMatrix {
        val strength = recipe.strength
        val saturation = 1f + (recipe.saturation - 1f) * strength
        val contrast = 1f + (recipe.contrast - 1f) * strength
        val warmth = recipe.warmth * strength
        val translate = (1f - contrast) * 127.5f

        val result = ColorMatrix()
        result.setSaturation(saturation)
        result.postConcat(
            ColorMatrix(
                floatArrayOf(
                    contrast, 0f, 0f, 0f, translate + warmth * 18f,
                    0f, contrast, 0f, 0f, 0f,
                    0f, 0f, contrast, 0f, translate - warmth * 18f,
                    0f, 0f, 0f, 1f, 0f,
                ),
            ),
        )
        return result
    }

    private fun safe(value: String): String =
        value.replace(Regex("[^A-Za-z0-9_-]"), "_").take(48)
}
