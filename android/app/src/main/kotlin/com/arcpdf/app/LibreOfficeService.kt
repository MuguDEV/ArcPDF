package com.arcpdf.app

import android.app.Service
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.res.AssetManager
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import android.util.Log
import java.io.DataInputStream
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.UUID
import org.libreoffice.kit.Document
import org.libreoffice.kit.LibreOfficeKit
import org.libreoffice.kit.Office

class LibreOfficeService : Service() {
    private lateinit var worker: HandlerThread
    private lateinit var messenger: Messenger
    private var office: Office? = null

    override fun onCreate() {
        super.onCreate()
        worker = HandlerThread("LibreOffice").apply { start() }
        messenger = Messenger(Handler(worker.looper) { request ->
            val data = try {
                convert(request.data)
            } catch (failure: OfficeFailure) {
                Bundle().apply { putString("error", failure.code) }
            } catch (failure: LinkageError) {
                diagnose("Engine linking failed", failure)
                Bundle().apply { putString("error", "engine") }
            } catch (failure: Exception) {
                diagnose("Conversion threw an exception", failure)
                Bundle().apply { putString("error", "conversion") }
            }
            try {
                request.replyTo.send(Message.obtain(null, 0, request.arg1, 0).apply {
                    this.data = data
                })
            } catch (_: RemoteException) {
                discardOfficePreview(cacheDir, data.getString("preview"))
            }
            true
        })
    }

    override fun onBind(intent: Intent?): IBinder = messenger.binder

    override fun onDestroy() {
        // Pending native work must release its document before the worker exits.
        Handler(worker.looper).post {
            office?.destroy()
            worker.quitSafely()
        }
        super.onDestroy()
    }

    private fun convert(args: Bundle): Bundle {
        val source = args.getString("path")?.let(::File) ?: throw OfficeFailure("missing")
        val extension = source.extension.lowercase(Locale.ROOT)
        if (extension !in supportedFormats || !source.isFile) throw OfficeFailure("missing")
        if (source.length() > inputLimit) throw OfficeFailure("size")

        val root = officePreviewRoot(cacheDir).apply { mkdirs() }
        val expireBefore = System.currentTimeMillis() - 24 * 60 * 60 * 1000L
        root.listFiles()?.filter { it.lastModified() < expireBefore }?.forEach { it.deleteRecursively() }
        val folder = File(root, UUID.randomUUID().toString())
        if (!folder.mkdir()) throw IOException("Failed to create preview directory")
        val input = File(folder, "original.$extension")
        val output = File(folder, "preview.pdf")
        var succeeded = false
        try {
            // A fixed name in an app-only directory keeps the original outside
            // LibreOffice's workspace and prevents any save-back to the source.
            source.inputStream().use { sourceStream ->
                input.outputStream().use { target ->
                    val buffer = ByteArray(64 * 1024)
                    var total = 0L
                    while (true) {
                        val count = sourceStream.read(buffer)
                        if (count == -1) break
                        total += count
                        if (total > inputLimit) throw OfficeFailure("size")
                        target.write(buffer, 0, count)
                    }
                }
            }
            exportPdf(input, output, args.getString("password"))
            if (!output.isFile || output.length() <= 5) {
                diagnose("LibreOffice returned without a PDF")
                throw OfficeFailure("conversion")
            }
            if (output.length() > 128L * 1024 * 1024) throw OfficeFailure("output_size")
            val header = DataInputStream(output.inputStream()).use { stream ->
                ByteArray(5).also(stream::readFully).decodeToString()
            }
            if (header != "%PDF-") {
                throw OfficeFailure("conversion")
            }
            succeeded = true
            return Bundle().apply { putString("preview", output.absolutePath) }
        } finally {
            input.delete()
            if (!succeeded) folder.deleteRecursively()
        }
    }

    private fun exportPdf(input: File, output: File, password: String?) {
        val engine = office ?: initialize().also { office = it }
        val url = Uri.fromFile(input).toString()
        var requestedPassword = false
        val attemptedPassword = !password.isNullOrEmpty()
        engine.setMessageCallback { type, payload ->
            when (type) {
                Document.CALLBACK_DOCUMENT_PASSWORD -> {
                    val response = if (requestedPassword) null else password
                    requestedPassword = true
                    engine.setDocumentPassword(payload.ifEmpty { url }, response)
                }
                Document.CALLBACK_DOCUMENT_PASSWORD_TO_MODIFY ->
                    engine.setDocumentPassword(payload.ifEmpty { url }, null)
            }
        }
        try {
            // Android's upstream viewer passes a local path to documentLoad.
            val document = engine.documentLoad(input.absolutePath)
            if (document == null) {
                diagnose("LibreOffice load failed: ${engine.error}")
                throw OfficeFailure(when {
                    requestedPassword && attemptedPassword -> "wrong_password"
                    requestedPassword -> "password"
                    else -> "conversion"
                })
            }
            try {
                document.initializeForRendering()
                document.saveAs(Uri.fromFile(output).toString(), "pdf", "")
                if (!output.isFile) diagnose("LibreOffice export failed: ${engine.error}")
            } finally {
                document.destroy()
            }
        } finally {
            engine.setMessageCallback(null)
        }
    }

    private fun initialize(): Office {
        val data = File(applicationInfo.dataDir)
        val stamp = File(filesDir, "libreoffice-26.2.7.3")
        if (!stamp.isFile) {
            copyAssets(assets, "unpack", data)
            stamp.writeText("26.2.7.3")
        }
        if (debuggable) LibreOfficeKit.putenv("SAL_LOG=+WARN+INFO.lok")
        LibreOfficeKit.putenv("SAL_LOK_OPTIONS=compact_fonts")
        LibreOfficeKit.init(this)
        val handle = LibreOfficeKit.getLibreOfficeKitHandle() ?: throw OfficeFailure("engine")
        return Office(handle).apply {
            setOptionalFeatures(
                Document.LOK_FEATURE_DOCUMENT_PASSWORD or Document.LOK_FEATURE_DOCUMENT_PASSWORD_TO_MODIFY,
            )
        }
    }

    private fun copyAssets(manager: AssetManager, path: String, target: File) {
        val children = manager.list(path).orEmpty()
        if (children.isEmpty()) {
            manager.open(path).use { input -> target.outputStream().use { input.copyTo(it) } }
            return
        }
        target.mkdirs()
        for (child in children) {
            copyAssets(manager, "$path/$child", File(target, child))
        }
    }

    private val debuggable: Boolean
        get() = applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0

    private fun diagnose(message: String, failure: Throwable? = null) {
        if (debuggable) Log.w("ArcLibreOffice", message, failure)
    }

    private class OfficeFailure(val code: String) : RuntimeException()

    private companion object {
        const val inputLimit = 32L * 1024 * 1024
        val supportedFormats = setOf("doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt")
    }
}

internal fun officePreviewRoot(cache: File): File = File(cache, "office-previews")

internal fun discardOfficePreview(cache: File, path: String?) {
    val file = path?.let(::File) ?: return
    val parent = file.parentFile ?: return
    if (file.name == "preview.pdf" && validPreviewDirectory.matches(parent.name) &&
        parent.canonicalFile.parentFile == officePreviewRoot(cache).canonicalFile
    ) {
        file.delete()
        parent.delete()
    }
}

private val validPreviewDirectory = Regex("[0-9a-f-]{36}")
