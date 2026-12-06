package com.arcpdf.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.ColorMatrix
import android.graphics.ColorMatrixColorFilter
import android.graphics.Paint
import android.net.Uri
import android.os.Bundle
import android.util.AtomicFile
import android.view.View
import android.widget.RemoteViews
import io.flutter.util.PathUtils
import java.io.File
import java.io.IOException
import java.util.UUID
import org.json.JSONArray
import org.json.JSONException

class ContinueReadingWidget : PdfWidgetProvider(false)

class PinnedPdfWidget : PdfWidgetProvider(true)

abstract class PdfWidgetProvider(private val pinned: Boolean) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        ids.forEach { PdfWidgets.render(context, it, pinned) }
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        id: Int,
        options: Bundle,
    ) {
        PdfWidgets.render(context, id, pinned)
    }

    override fun onDeleted(context: Context, ids: IntArray) {
        if (pinned) PdfWidgets.removePins(context, ids)
    }
}

internal object PdfWidgets {
    const val CHANNEL = "com.arcpdf.app/home_widgets"
    const val OPEN_ACTION = "com.arcpdf.app.OPEN_HOME_WIDGET"
    private const val LATEST = "latest"
    private const val VERSION = "latestVersion"
    private const val PAGE = "page"
    private const val HIDE = "hideDetails"
    private const val TOKEN = "tapToken"

    private fun preferences(context: Context) =
        context.getSharedPreferences("home_widgets", Context.MODE_PRIVATE)

    private fun libraryFile(context: Context) =
        AtomicFile(File(context.noBackupFilesDir, "widget_library.json"))

    private fun thumbnailFile(context: Context) =
        File(context.cacheDir, "continue_widget_thumbnail.png")

    private fun pinKey(id: Int) = "pin:$id"

    private fun component(context: Context, pinned: Boolean) = ComponentName(
        context,
        if (pinned) PinnedPdfWidget::class.java else ContinueReadingWidget::class.java,
    )

    fun isPinnedWidget(context: Context, id: Int): Boolean =
        AppWidgetManager.getInstance(context).getAppWidgetInfo(id)?.provider ==
            component(context, true)

    private val File.directoryPrefix get() = path + File.separator

    private val File.version get() = "${lastModified()}:${length()}"

    private fun eligibleFile(context: Context, path: String?): File? {
        if (path == null) return null
        return try {
            val file = File(path)
            val resolved = file.canonicalFile
            val appData = File(context.applicationInfo.dataDir).canonicalFile
            val imports = File(context.filesDir, "shared_imports").canonicalFile
            val toolOutput = File(PathUtils.getDataDirectory(context), "ArcPDF").canonicalFile
            // Allow public files, imports and tool results. The encrypted Vault
            // and its decrypted previews are outside these directories.
            if (resolved.path.startsWith(appData.directoryPrefix) &&
                !resolved.path.startsWith(imports.directoryPrefix) &&
                !resolved.path.startsWith(toolOutput.directoryPrefix)) return null
            file.takeIf { it.isFile && it.canRead() }
        } catch (_: IOException) {
            null
        } catch (_: SecurityException) {
            null
        }
    }

    fun writeLibrary(context: Context, paths: List<String>) {
        val file = libraryFile(context)
        val output = file.startWrite()
        try {
            output.write(JSONArray(paths).toString().toByteArray(Charsets.UTF_8))
            file.finishWrite(output)
        } catch (error: IOException) {
            file.failWrite(output)
            throw error
        }
    }

    fun readLibrary(context: Context): List<File> {
        val data = try {
            JSONArray(libraryFile(context).readFully().toString(Charsets.UTF_8))
        } catch (_: IOException) {
            return emptyList()
        } catch (_: JSONException) {
            return emptyList()
        }
        return (0 until data.length())
            .mapNotNull { eligibleFile(context, data.getString(it)) }
            .distinctBy { it.path }
            .sortedWith(compareBy(String.CASE_INSENSITIVE_ORDER) { it.name })
    }

    private fun updateAll(context: Context, pinned: Boolean) {
        val manager = AppWidgetManager.getInstance(context)
        manager.getAppWidgetIds(component(context, pinned)).forEach {
            render(context, it, pinned)
        }
    }

    fun isHidden(context: Context) = preferences(context).getBoolean(HIDE, false)

    fun setHidden(context: Context, hide: Boolean) {
        preferences(context).edit().putBoolean(HIDE, hide).apply()
        if (hide) thumbnailFile(context).delete()
        updateAll(context, false)
        updateAll(context, true)
    }

    fun refreshPins(context: Context) = updateAll(context, true)

    fun updateLatest(context: Context, path: String?, page: Int): String? {
        val prefs = preferences(context)
        val file = eligibleFile(context, path)
        val version = file?.version
        val changed = prefs.getString(LATEST, null) != file?.path ||
            prefs.getString(VERSION, null) != version
        if (changed) thumbnailFile(context).delete()
        if (changed || prefs.getInt(PAGE, 1) != page) {
            prefs.edit()
                .putString(LATEST, file?.path)
                .putString(VERSION, version)
                .putInt(PAGE, page)
                .apply()
            updateAll(context, false)
        }
        return version?.takeIf { !isHidden(context) && !thumbnailFile(context).exists() }
    }

    fun updateThumbnail(context: Context, path: String, version: String, bytes: ByteArray) {
        val prefs = preferences(context)
        if (isHidden(context) || path != prefs.getString(LATEST, null) ||
            version != prefs.getString(VERSION, null) ||
            eligibleFile(context, path)?.version != version ||
            bytes.size > 256 * 1024) return
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return
        try {
            val gray = Bitmap.createBitmap(bitmap.width, bitmap.height, Bitmap.Config.ARGB_8888)
            try {
                val matrix = ColorMatrix().apply { setSaturation(0f) }
                val paint = Paint().apply { colorFilter = ColorMatrixColorFilter(matrix) }
                Canvas(gray).drawBitmap(bitmap, 0f, 0f, paint)
                thumbnailFile(context).outputStream().use {
                    gray.compress(Bitmap.CompressFormat.PNG, 100, it)
                }
            } finally {
                gray.recycle()
            }
        } finally {
            bitmap.recycle()
        }
        updateAll(context, false)
    }

    fun pin(context: Context, id: Int, path: String): Boolean {
        if (!isPinnedWidget(context, id)) return false
        val file = eligibleFile(context, path) ?: return false
        preferences(context).edit().putString(pinKey(id), file.path).apply()
        render(context, id, true)
        return true
    }

    fun removePins(context: Context, ids: IntArray) {
        val edit = preferences(context).edit()
        ids.forEach { edit.remove(pinKey(it)) }
        edit.apply()
    }

    fun removeDocument(context: Context, path: String) {
        val prefs = preferences(context)
        fun canonical(value: String) = try {
            File(value).canonicalPath
        } catch (_: IOException) {
            value
        }
        val canonicalPath = canonical(path)
        fun matches(key: String) = prefs.getString(key, null)?.let(::canonical) == canonicalPath

        if (matches(LATEST)) {
            prefs.edit().remove(LATEST).remove(VERSION).remove(PAGE).apply()
            thumbnailFile(context).delete()
            updateAll(context, false)
        }
        val manager = AppWidgetManager.getInstance(context)
        manager.getAppWidgetIds(component(context, true)).forEach { id ->
            if (matches(pinKey(id))) {
                removePins(context, intArrayOf(id))
                render(context, id, true)
            }
        }
    }

    fun openPath(context: Context, intent: Intent): String? {
        if (intent.action != OPEN_ACTION) return null
        val uri = intent.data ?: return null
        val prefs = preferences(context)
        val token = prefs.getString(TOKEN, null) ?: return null
        if (uri.scheme != "arcpdf-widget" || uri.host != token) return null
        val id = uri.lastPathSegment?.toIntOrNull() ?: return null
        val provider = AppWidgetManager.getInstance(context).getAppWidgetInfo(id)?.provider
        val key = when (provider) {
            component(context, false) -> LATEST
            component(context, true) -> pinKey(id)
            else -> return null
        }
        return eligibleFile(context, prefs.getString(key, null))?.path
    }

    fun render(context: Context, id: Int, pinned: Boolean) {
        val manager = AppWidgetManager.getInstance(context)
        val prefs = preferences(context)
        val hidden = isHidden(context)
        val path = prefs.getString(if (pinned) pinKey(id) else LATEST, null)
        val file = eligibleFile(context, path)
        val label = context.getString(if (pinned) R.string.widget_pinned else R.string.widget_continue)
        val views = RemoteViews(context.packageName, R.layout.arcpdf_widget)
        views.setTextViewText(R.id.widget_title, if (hidden) label else file?.name ?: label)
        val subtitle = when {
            file == null && path != null -> context.getString(R.string.widget_pdf_unavailable)
            file == null && pinned -> context.getString(R.string.widget_pinned_empty)
            file == null -> context.getString(R.string.widget_continue_empty)
            pinned -> if (hidden) "" else label
            else -> context.getString(R.string.widget_page, prefs.getInt(PAGE, 1))
        }
        views.setTextViewText(R.id.widget_subtitle, subtitle)
        views.setViewVisibility(
            R.id.widget_subtitle,
            if (subtitle.isEmpty()) View.GONE else View.VISIBLE,
        )
        val options = manager.getAppWidgetOptions(id)
        val thumbnail = if (!pinned && !hidden && file != null &&
            file.version == prefs.getString(VERSION, null) &&
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250) >= 160 &&
            options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 110) >= 64
        ) {
            val image = thumbnailFile(context)
            if (image.isFile) BitmapFactory.decodeFile(image.path) else null
        } else {
            null
        }
        views.setImageViewBitmap(R.id.widget_thumbnail, thumbnail)
        views.setViewVisibility(R.id.widget_thumbnail, if (thumbnail == null) View.GONE else View.VISIBLE)

        val tap = if (pinned && file == null) {
            Intent(context, PinnedPdfConfigurationActivity::class.java)
                .putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, id)
        } else {
            val token = prefs.getString(TOKEN, null) ?: UUID.randomUUID().toString().also {
                prefs.edit().putString(TOKEN, it).apply()
            }
            Intent(context, MainActivity::class.java)
                .setAction(OPEN_ACTION)
                .setData(Uri.Builder().scheme("arcpdf-widget").authority(token).appendPath(id.toString()).build())
        }
        views.setOnClickPendingIntent(
            R.id.widget_root,
            PendingIntent.getActivity(
                context,
                id,
                tap.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                PendingIntent.FLAG_IMMUTABLE,
            ),
        )
        manager.updateAppWidget(id, views)
    }
}
