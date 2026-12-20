package com.guangji.photoguide.render

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import android.content.pm.PackageManager
import android.Manifest
import android.net.Uri
import java.io.File
import java.util.UUID

object GalleryExporter {
    @Synchronized fun export(context: Context,requestId: String,path: String): Map<String,Any> {
        require(requestId.isNotBlank()) { "REQUEST_ID_REQUIRED" }
        val file=File(path)
        require(file.isFile && file.canonicalPath.startsWith(context.filesDir.canonicalPath+File.separator)) { "PRIVATE_JPEG_REQUIRED" }
        if(Build.VERSION.SDK_INT<29 && context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE)!=PackageManager.PERMISSION_GRANTED)
            throw SecurityException("STORAGE_PERMISSION_REQUIRED")
        val resolver=context.contentResolver
        val preferences=context.getSharedPreferences("gallery_exports",Context.MODE_PRIVATE)
        val key="$requestId:$path"
        preferences.getString(key,null)?.let { previous ->
            val valid=runCatching { resolver.openFileDescriptor(Uri.parse(previous),"r")?.use { true } ?: false }.getOrDefault(false)
            if(valid) return mapOf("uri" to previous,"reused" to true)
        }
        val name="GuangJi_${UUID.randomUUID()}.jpg"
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
        } catch(error: Throwable) { resolver.delete(uri,null,null);throw error }
    }
}
