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
 * 静态照片渲染基线。
 *
 * 这一版做 EXIF 转正 + 色彩矩阵，先打通 renderPhoto 接口；
 * 手册第 3 周要求的 GPU LUT、颗粒和边框在后续替换内部实现，
 * 外部方法签名保持不变。
 */
object PhotoRenderer {
    fun render(
        context: Context,
        inputPath: String,
        recipeMap: Map<*, *>?,
    ): Map<String, Any> {
        val recipe = FilterRecipe.fromMap(recipeMap)
        val input = File(inputPath)
        require(input.isFile) { "INPUT_NOT_FOUND" }

        val decoded = BitmapFactory.decodeFile(input.absolutePath)
            ?: throw IllegalArgumentException("DECODE_FAILED")
        val oriented = applyExif(decoded, input)

        val outputBitmap = Bitmap.createBitmap(
            oriented.width,
            oriented.height,
            Bitmap.Config.ARGB_8888,
        )
        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            colorFilter = ColorMatrixColorFilter(buildColorMatrix(recipe))
        }
        Canvas(outputBitmap).drawBitmap(oriented, 0f, 0f, paint)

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

        if (oriented !== decoded) oriented.recycle()
        decoded.recycle()
        outputBitmap.recycle()

        return mapOf(
            "path" to output.absolutePath,
            "recipeId" to recipe.id,
            "version" to recipe.version,
            "width" to outputWidth,
            "height" to outputHeight,
        )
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
