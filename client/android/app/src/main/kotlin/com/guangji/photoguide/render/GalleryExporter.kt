package com.guangji.photoguide.render

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.content.pm.PackageManager
import android.Manifest
import android.net.Uri
import android.graphics.BitmapFactory
import java.io.File
import java.util.UUID

object GalleryExporter {
    @Synchronized fun export(context: Context,requestId: String,path: String,kind: String? = null): Map<String,Any> {
        require(requestId.isNotBlank()) { "REQUEST_ID_REQUIRED" }
        val file=File(path)
        require(file.isFile && file.canonicalPath.startsWith(context.filesDir.canonicalPath+File.separator)) { "PRIVATE_JPEG_REQUIRED" }
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.absolutePath, bounds)
        require(bounds.outMimeType == "image/jpeg" && bounds.outWidth > 0 && bounds.outHeight > 0) {
            "JPEG_NOT_READABLE"
        }
        if(Build.VERSION.SDK_INT<29 && context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)!=PackageManager.PERMISSION_GRANTED)
            throw SecurityException("STORAGE_PERMISSION_REQUIRED")
        val resolver=context.contentResolver
        val preferences=context.getSharedPreferences("gallery_exports",Context.MODE_PRIVATE)
        val key="$requestId:${file.canonicalPath}"
        val previousKey="$requestId:$path"
        listOfNotNull(preferences.getString(key,null), preferences.getString(previousKey,null)).distinct().forEach { previous ->
            val valid=runCatching { resolver.openFileDescriptor(Uri.parse(previous),"r")?.use { it.statSize != 0L } ?: false }.getOrDefault(false)
            if(valid) return mapOf("uri" to previous,"reused" to true)
        }
        val label = if (kind == "original") "Original" else "Rendered"
        val name="GuangJi_${label}_${UUID.randomUUID()}.jpg"
        val values=ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME,name);put(MediaStore.Images.Media.MIME_TYPE,"image/jpeg")
            if(Build.VERSION.SDK_INT>=29) {
                put(MediaStore.Images.Media.RELATIVE_PATH,"Pictures/光迹")
                put(MediaStore.Images.Media.IS_PENDING,1)
            } else {
                val directory=File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES),"光迹")
                check(directory.isDirectory || directory.mkdirs()) { "STORAGE_DIRECTORY_FAILED" }
                put(MediaStore.Images.Media.DATA,File(directory,name).absolutePath)
            }
        }
        val uri=checkNotNull(resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI,values)) { "MEDIASTORE_INSERT_FAILED" }
        try {
            checkNotNull(resolver.openOutputStream(uri)).use { stream -> file.inputStream().use { it.copyTo(stream) } }
            if(Build.VERSION.SDK_INT>=29) check(resolver.update(uri,ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING,0) },null,null)>0)
            check(preferences.edit().putString(key,uri.toString()).commit()) { "EXPORT_RECORD_FAILED" }
            return mapOf("uri" to uri.toString(),"displayName" to name,"reused" to false)
        } catch(error: Throwable) {
            runCatching { resolver.delete(uri,null,null) }.exceptionOrNull()?.let(error::addSuppressed)
            throw error
        }
    }
}
