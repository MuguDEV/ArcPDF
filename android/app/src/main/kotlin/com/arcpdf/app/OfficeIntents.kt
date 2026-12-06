package com.arcpdf.app

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.Locale
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

internal class OfficeIntents(private val context: Context, messenger: BinaryMessenger) {
    private val pending = ArrayDeque<Intent>()
    private val channel = MethodChannel(
        messenger, "com.arcpdf.app/office_intents", StandardMethodCodec.INSTANCE,
        messenger.makeBackgroundTaskQueue(),
    )

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "take") {
                result.notImplemented()
            } else {
                val intents = synchronized(pending) { pending.toList().also { pending.clear() } }
                result.success(intents.mapNotNull(::importFile))
            }
        }
    }

    fun accept(intent: Intent, notify: Boolean = true): Boolean {
        if (intent.action != Intent.ACTION_VIEW && intent.action != Intent.ACTION_SEND) return false
        val uri = uriFrom(intent) ?: return false
        if (uri.scheme != "file" && uri.scheme != "content") return false
        if (intent.type?.lowercase(Locale.ROOT) !in types &&
            uri.lastPathSegment?.substringAfterLast('.')?.lowercase(Locale.ROOT) !in types.values
        ) return false
        synchronized(pending) { pending.addLast(intent) }
        if (notify) channel.invokeMethod("available", null)
        return true
    }

    @Suppress("DEPRECATION")
    private fun uriFrom(intent: Intent): Uri? =
        if (intent.action == Intent.ACTION_VIEW) intent.data
        else intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)

    private fun importFile(intent: Intent): Map<String, String>? {
        val uri = uriFrom(intent) ?: return null
        val resolver = context.contentResolver
        var temporary: File? = null
        try {
            val displayName = if (uri.scheme == "content") {
                resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                    ?.use { if (it.moveToFirst()) it.getString(0) else null }
            } else uri.lastPathSegment
            val leaf = displayName?.substringAfterLast('/')?.substringAfterLast('\\')
                ?.replace(Regex("[\\p{Cntrl}]"), "")?.take(160).orEmpty()
            val suffix = leaf.substringAfterLast('.').lowercase(Locale.ROOT)
            val extension = if (suffix in types.values) suffix else
                types[resolver.getType(uri)?.lowercase(Locale.ROOT)]
                    ?: types[intent.type?.lowercase(Locale.ROOT)] ?: return null
            val name = if (suffix == extension) leaf else
                "${leaf.ifBlank { "Document" }}.$extension"
            val root = File(context.filesDir, "office-imports").apply { mkdirs() }
            temporary = File.createTempFile("office-", ".tmp", root)
            val digest = MessageDigest.getInstance("SHA-256")
            resolver.openInputStream(uri)?.use { input ->
                temporary.outputStream().use { output ->
                    val buffer = ByteArray(64 * 1024)
                    var size = 0L
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        size += count
                        if (size > 32L * 1024 * 1024) return null
                        digest.update(buffer, 0, count)
                        output.write(buffer, 0, count)
                    }
                }
            } ?: return null
            val hash = digest.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
            val folder = File(root, hash).apply { mkdirs() }
            val file = File(folder, name)
            if (!file.exists() && !temporary.renameTo(file)) throw IOException("Import rename failed")
            return mapOf("path" to file.absolutePath, "name" to name)
        } catch (_: Exception) {
            return null
        } finally {
            temporary?.delete()
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        synchronized(pending) { pending.clear() }
    }

    private companion object {
        val types = mapOf(
            "application/msword" to "doc",
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document" to "docx",
            "application/vnd.ms-excel" to "xls",
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" to "xlsx",
            "application/vnd.ms-powerpoint" to "ppt",
            "application/vnd.openxmlformats-officedocument.presentationml.presentation" to "pptx",
            "text/plain" to "txt",
        )
    }
}
