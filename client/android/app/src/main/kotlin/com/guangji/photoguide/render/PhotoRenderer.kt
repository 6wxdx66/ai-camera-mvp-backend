package com.guangji.photoguide.render

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

/** B's static LUT path, with strict failure and bounded row working memory. */
object PhotoRenderer {
    fun render(context: Context,inputPath: String,recipeMap: Map<*,*>?): Map<String,Any> {
        val start=System.nanoTime()
        val info=FilterCatalog.find(recipeMap?.get("id")?.toString()) ?: error("UNKNOWN_FILTER")
        val version=(recipeMap?.get("version") as? Number)?.toInt() ?: info.version
        require(version==info.version) { "RECIPE_VERSION_MISMATCH" }
        val strength=(recipeMap?.get("strength") as? Number)?.toFloat() ?: info.defaultStrength
        require(strength.isFinite() && strength in 0f..1f) { "INVALID_STRENGTH" }
        val recipe=FilterCatalog.recipeFor(info.id,strength)
        require(FilterCatalog.isReady(context,info)) { "FILTER_NOT_READY" }
        recipeMap?.get("lutSha256")?.let { require(it==recipe.lutSha256) { "LUT_SHA_MISMATCH" } }
        val input=File(inputPath)
        require(input.isFile && input.canonicalPath.startsWith(context.filesDir.canonicalPath+File.separator)) { "INPUT_NOT_FOUND_OR_NOT_PRIVATE" }
        val bounds=BitmapFactory.Options().apply { inJustDecodeBounds=true }
        BitmapFactory.decodeFile(inputPath,bounds)
        require(bounds.outWidth>0 && bounds.outHeight>0 && bounds.outWidth.toLong()*bounds.outHeight<=32_000_000L) { "IMAGE_TOO_LARGE" }
        val runtime=Runtime.getRuntime()
        val available=runtime.maxMemory()-(runtime.totalMemory()-runtime.freeMemory())
        require(bounds.outWidth.toLong()*bounds.outHeight*8+16_000_000L<=available) { "INSUFFICIENT_RENDER_MEMORY" }
        val decoded=BitmapFactory.decodeFile(inputPath,BitmapFactory.Options().apply {
            inMutable=true;inPreferredConfig=Bitmap.Config.ARGB_8888
            if(android.os.Build.VERSION.SDK_INT>=26) inPreferredColorSpace=android.graphics.ColorSpace.get(android.graphics.ColorSpace.Named.SRGB)
        }) ?: error("DECODE_FAILED")
        var oriented: Bitmap?=null
        var output: File?=null
        try {
            oriented=applyExif(decoded,input)
            if(oriented !== decoded) decoded.recycle()
            if (!oriented.isMutable) {
                val mutable=oriented.copy(Bitmap.Config.ARGB_8888,true)
                oriented.recycle();oriented=checkNotNull(mutable)
            }
            val working=oriented
            if(recipe.lut!=null && strength>0f) {
                // GPU atlas stores 8-bit RGBA; use the same quantized nodes, same trilinear lookup.
                val lut=Lut3D.load(context,recipe.lut).previewQuantized()
                val rows=IntArray(working.width*16)
                val sample=FloatArray(3)
                var y=0
                while(y<working.height) {
                    val h=minOf(16,working.height-y)
                    working.getPixels(rows,0,working.width,0,y,working.width,h)
                    for(i in 0 until working.width*h) rows[i]=FilterPixels.apply(rows[i],lut,strength,sample)
                    working.setPixels(rows,0,working.width,0,y,working.width,h);y+=h
                }
            }
            val directory=File(context.filesDir,"renders").apply { check(isDirectory || mkdirs()) { "RENDER_DIRECTORY_FAILED" } }
            output=File(directory,"${recipe.id}_${UUID.randomUUID()}.jpg")
            FileOutputStream(output).use { check(working.compress(Bitmap.CompressFormat.JPEG,92,it)) { "JPEG_WRITE_FAILED" };it.fd.sync() }
            ExifInterface(output).apply { setAttribute(ExifInterface.TAG_ORIENTATION,ExifInterface.ORIENTATION_NORMAL.toString());saveAttributes() }
            return mapOf("path" to output.absolutePath,"recipeId" to recipe.id,"version" to recipe.version,
                "strength" to recipe.strength,"lutSha256" to (recipe.lutSha256 ?: ""),
                "renderApplied" to (recipe.lut!=null && strength>0),"renderStatus" to "ready",
                "width" to working.width,"height" to working.height,"exifOrientation" to 1,
                "colorSpace" to "sRGB","renderDurationMs" to (System.nanoTime()-start)/1_000_000)
        } catch(error: Throwable) { output?.delete();throw error }
        finally { oriented?.let { if(!it.isRecycled) it.recycle() };if(!decoded.isRecycled) decoded.recycle() }
    }
    internal fun applyExif(bitmap: Bitmap, file: File): Bitmap {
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

}
