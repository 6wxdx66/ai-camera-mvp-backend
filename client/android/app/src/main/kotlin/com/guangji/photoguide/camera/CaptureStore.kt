package com.guangji.photoguide.camera

import android.content.Context
import java.io.File

/**
 * 原片写入应用私有目录。
 *
 * 先写 .tmp，成功后 rename 成 .jpg，避免失败时留下半张可被相册扫描到的文件。
 */
class CaptureStore(context: Context) {
    private val root = File(context.filesDir, "captures").apply { mkdirs() }

    fun newTempFile(requestId: String): File {
        val file = File(root, "${safe(requestId)}.tmp")
        if (file.exists()) file.delete()
        return file
    }

    fun commit(temp: File, requestId: String): File {
        val target = File(root, "${safe(requestId)}.jpg")
        if (target.exists()) target.delete()
        if (!temp.renameTo(target)) {
            temp.copyTo(target, overwrite = true)
            temp.delete()
        }
        return target
    }

    fun discard(temp: File) {
        if (temp.exists()) temp.delete()
    }

    private fun safe(value: String): String =
        value.replace(Regex("[^A-Za-z0-9_-]"), "_").take(64)
}
