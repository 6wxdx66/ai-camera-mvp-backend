package com.guangji.photoguide.render
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import androidx.exifinterface.media.ExifInterface
import java.io.File
import java.io.FileOutputStream
import kotlin.math.pow
/** B 35cbd07 combined algorithm; legacy PhotoRenderer remains unchanged. */
object CombinedRenderer {
private fun applyExif(bitmap: Bitmap,file: File)=PhotoRenderer.applyExif(bitmap,file)
private fun readExifOrientation(file: File)=ExifInterface(file).getAttributeInt(ExifInterface.TAG_ORIENTATION,0)
    fun renderCombined(
        context: Context,
        inputPath: String,
        options: RenderOptions,
        previewMax: Int = 0,
    ): Map<String, Any?> {
        val input = File(inputPath)
        if(!input.isFile)throw RenderException("INPUT_NOT_FOUND","input file does not exist")
        require(input.canonicalPath.startsWith(context.filesDir.canonicalPath+File.separator)) { "PRIVATE_JPEG_REQUIRED" }
        val bounds=BitmapFactory.Options().apply { inJustDecodeBounds=true }
        BitmapFactory.decodeFile(inputPath,bounds)
        val runtime=Runtime.getRuntime()
        var sample=1
        if(previewMax>0)while(maxOf(bounds.outWidth,bounds.outHeight)/sample>previewMax)sample*=2
        val available=runtime.maxMemory()-(runtime.totalMemory()-runtime.freeMemory())
        require(bounds.outWidth>0 && bounds.outHeight>0 && bounds.outWidth.toLong()*bounds.outHeight<=32_000_000 && bounds.outWidth.toLong()*bounds.outHeight/sample/sample*12+16_000_000<available) { "INSUFFICIENT_RENDER_MEMORY" }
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
                BitmapFactory.decodeFile(input.absolutePath,BitmapFactory.Options().apply { inSampleSize=sample;inPreferredConfig=Bitmap.Config.ARGB_8888; if(android.os.Build.VERSION.SDK_INT>=26) inPreferredColorSpace=android.graphics.ColorSpace.get(android.graphics.ColorSpace.Named.SRGB) })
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
            val outputPlan = if(previewMax>0) File(context.cacheDir,"edit_preview_${java.util.UUID.randomUUID()}.jpg") to false else resolveOutput(context, input, options, renderId)
            val output = outputPlan.first
            val replacedExisting = outputPlan.second
            val temp = File(output.parentFile, ".render_${System.nanoTime()}.tmp")
            var moved = false
            try {
                FileOutputStream(temp).use { stream ->
                    if (!finalBitmap.compress(Bitmap.CompressFormat.JPEG, 92, stream)) {
                        throw RenderException("ENCODE_FAILED", "JPEG encode failed")
                    }
                    stream.fd.sync()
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
                "lutSha256" to (info.lutSha256 ?: ""),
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

    private fun cropBitmap(
        source: Bitmap,
        crop: RenderCrop,
    ): Bitmap {
        val width = source.width
        val height = source.height
        val left = (crop.x * width).toInt().coerceIn(0, width - 1)
        val top = (crop.y * height).toInt().coerceIn(0, height - 1)
        val right = ((crop.x + crop.w) * width).toInt().coerceAtMost(width)
        val bottom = ((crop.y + crop.h) * height).toInt().coerceAtMost(height)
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
        val result=source.copy(Bitmap.Config.ARGB_8888,true) ?: error("OUT_OF_MEMORY")
        val pixels = IntArray(width * 16)
        val gain=2f.pow(options.exposureEv)
        val sample=FloatArray(3)
        for(y in 0 until height step 16) {
        val rows=minOf(16,height-y)
        source.getPixels(pixels,0,width,0,y,width,rows)
        for (i in 0 until width*rows) {
            pixels[i]=CombinedPixels.apply(pixels[i],options,lut,gain,sample)
        }
        result.setPixels(pixels,0,width,0,y,width,rows)
        }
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
            if (!requested.canonicalPath.startsWith(File(context.filesDir,"renders").canonicalPath+File.separator)) throw RenderException("OUTPUT_WRITE_FAILED","output must stay in private renders")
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

}