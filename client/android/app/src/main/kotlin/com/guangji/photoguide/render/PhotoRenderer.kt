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

/**
 * 静态照片渲染。
 *
 * 新滤镜走 .cube 3D LUT（CPU 基线）；旧配方仍走 ColorMatrix。
 * 实时预览在 FilterPreviewEffect.kt，不在这里。
 */
object PhotoRenderer {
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

    private fun applyExif(bitmap: Bitmap, file: File): Bitmap {
        val orientation = ExifInterface(file.absolutePath).getAttributeInt(
            ExifInterface.TAG_ORIENTATION,
            ExifInterface.ORIENTATION_NORMAL,
        )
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
