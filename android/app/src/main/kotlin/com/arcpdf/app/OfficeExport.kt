package com.arcpdf.app

import android.app.Activity
import android.content.Intent
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class OfficeExport(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "com.arcpdf.app/office_export")
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: Pair<File, MethodChannel.Result>? = null

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "savePdf") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            val source = path?.let(::File)
            val name = call.argument<String>("name")
            if (pending != null || source == null || name.isNullOrBlank() ||
                !isOfficeOutput(activity.cacheDir, source, "preview.pdf") || !source.isFile
            ) {
                result.error("unavailable", null, null)
                return@setMethodCallHandler
            }
            try {
                pending = source to result
                @Suppress("DEPRECATION")
                activity.startActivityForResult(Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/pdf"
                    putExtra(Intent.EXTRA_TITLE, name)
                }, requestCode)
            } catch (_: Exception) {
                pending = null
                result.error("save_failed", null, null)
            }
        }
    }

    fun onResult(request: Int, resultCode: Int, data: Intent?): Boolean {
        if (request != requestCode) return false
        val (source, result) = pending ?: return true
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return true
        }
        worker.execute {
            try {
                source.inputStream().use { input ->
                    val output = activity.contentResolver.openOutputStream(uri, "w") ?: throw IOException()
                    output.use { input.copyTo(it) }
                }
                result.success(true)
            } catch (_: Exception) {
                result.error("save_failed", null, null)
            }
        }
        return true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending?.second?.error("unavailable", null, null)
        pending = null
        worker.shutdown()
    }

    private companion object {
        const val requestCode = 9043
    }
}
