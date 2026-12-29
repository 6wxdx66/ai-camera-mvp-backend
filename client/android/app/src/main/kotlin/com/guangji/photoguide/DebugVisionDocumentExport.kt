
package com.guangji.photoguide

import android.app.Activity
import android.content.Intent
import android.provider.DocumentsContract
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** One Debug document-picker request and immutable platform message at a time. */
internal class DebugVisionDocumentExport(
    private val activity: Activity,
    messenger: BinaryMessenger,
) {
    private data class Pending(val bytes: ByteArray, val reply: MethodChannel.Result)
    private var pending: Pending? = null
    private var writing = false
    private val channel = MethodChannel(messenger, "guangji/debug_vision_document")

    init {
        channel.setMethodCallHandler { call, reply ->
            if (call.method != "saveJson") {
                reply.notImplemented()
                return@setMethodCallHandler
            }
            if (pending != null) {
                reply.error("EXPORT_BUSY", null, null)
                return@setMethodCallHandler
            }
            val name = call.argument<String>("fileName")
            val bytes = call.argument<ByteArray>("bytes")
            if (name == null || !FILENAME.matches(name) || bytes == null || bytes.isEmpty()) {
                reply.error("INVALID_EXPORT", null, null)
                return@setMethodCallHandler
            }
            pending = Pending(bytes, reply)
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/json"
                putExtra(Intent.EXTRA_TITLE, name)
            }
            try {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(intent, REQUEST)
            } catch (_: Exception) {
                pending = null
                reply.error("DOCUMENT_PICKER_FAILED", null, null)
            }
        }
    }

    fun consumeResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST) return false
        val request = pending ?: return true
        if (writing) return true
        if (resultCode == Activity.RESULT_CANCELED) {
            pending = null
            request.reply.success("cancelled")
            return true
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null || uri.scheme != "content") {
            pending = null
            request.reply.error("INVALID_DOCUMENT", null, null)
            return true
        }

        writing = true
        val resolver = activity.contentResolver
        Thread({
            val saved = runCatching {
                val stream = checkNotNull(resolver.openOutputStream(uri, "wt"))
                stream.use { it.write(request.bytes) }
            }.isSuccess
            if (!saved) {
                // This URI came from CREATE_DOCUMENT for this request only.
                runCatching { DocumentsContract.deleteDocument(resolver, uri) }
            }
            activity.runOnUiThread {
                if (pending === request) {
                    pending = null
                    writing = false
                    if (saved) request.reply.success("saved")
                    else request.reply.error("DOCUMENT_WRITE_FAILED", null, null)
                }
            }
        }, "debug-vision-export").start()
        return true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending?.reply?.error("EXPORT_ACTIVITY_CLOSED", null, null)
        pending = null
    }

    private companion object {
        const val REQUEST = 6158
        val FILENAME = Regex("vision-[A-Za-z0-9_.-]{1,96}\\.json")
    }
}
