package com.guangji.photoguide.render

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest

/** Regenerable cache only; sampled decoding never loads the full-resolution image. */
object PhotoThumbnails {
    internal fun sampleSize(width: Int,height: Int): Int {
        require(width>0 && height>0)
        var sample=1
        while(maxOf(width,height)/sample>640) sample*=2
        return sample
    }
    fun create(context: Context, inputPath: String, key: String): String {
        val source=File(inputPath)
        require(source.isFile && source.canonicalPath.startsWith(context.filesDir.canonicalPath+File.separator)) { "PRIVATE_JPEG_REQUIRED" }
        val name=MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).joinToString(""){"%02x".format(it)}
        val folder=File(context.cacheDir,"work_thumbs").apply { check(isDirectory || mkdirs()) }
        val output=File(folder,"$name.jpg")
        if(output.isFile && output.length()>0) return output.absolutePath
        val bounds=BitmapFactory.Options().apply { inJustDecodeBounds=true }
        BitmapFactory.decodeFile(inputPath,bounds)
        require(bounds.outWidth>0 && bounds.outHeight>0) { "INVALID_JPEG" }
        val sample=sampleSize(bounds.outWidth,bounds.outHeight)
        val decoded=checkNotNull(BitmapFactory.decodeFile(inputPath,BitmapFactory.Options().apply { inSampleSize=sample;inPreferredConfig=Bitmap.Config.ARGB_8888 }))
        var oriented: Bitmap?=null
        var scaled: Bitmap?=null
        val temp=File(folder,"$name.tmp")
        try {
            oriented=PhotoRenderer.applyExif(decoded,source)
            val factor=minOf(1f,320f/maxOf(oriented.width,oriented.height))
            scaled=Bitmap.createScaledBitmap(oriented,maxOf(1,(oriented.width*factor).toInt()),maxOf(1,(oriented.height*factor).toInt()),true)
            FileOutputStream(temp).use { check(scaled.compress(Bitmap.CompressFormat.JPEG,82,it));it.fd.sync() }
            check(temp.renameTo(output)) { "THUMBNAIL_WRITE_FAILED" }
            return output.absolutePath
        } finally {
            temp.delete()
            listOfNotNull(scaled,oriented,decoded).distinct().forEach { if(!it.isRecycled) it.recycle() }
        }
    }
}
