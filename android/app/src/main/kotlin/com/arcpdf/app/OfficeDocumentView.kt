package com.arcpdf.app

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.view.Gravity
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.TextView
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.util.Locale

internal class OfficeDocumentViewFactory : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val arguments = args as? Map<*, *>
        val path = arguments?.get("path") as? String
        return OfficeDocumentView(context, path?.let(::File), arguments?.get("dark") == true)
    }
}

private class OfficeDocumentView(
    context: Context,
    file: File?,
    dark: Boolean,
) : PlatformView {
    private val container = FrameLayout(context)
    private var webView: WebView? = null

    init {
        // Resolve and check the selected file on the WebView request thread.
        val source = OfficeDocumentSource(context, file)
        val url = Uri.parse(OfficeDocumentSource.ORIGIN).buildUpon()
            .appendPath("viewer.html")
            .appendQueryParameter("theme", if (dark) "dark" else "light")
            .build()
        try {
            webView = WebView(context).also { reader ->
                reader.setBackgroundColor(if (dark) Color.BLACK else Color.WHITE)
                reader.settings.apply {
                    javaScriptEnabled = true // The bundled renderer runs in a dedicated worker.
                    allowFileAccess = false
                    allowContentAccess = false
                }
                reader.webViewClient = object : WebViewClient() {
                    override fun shouldInterceptRequest(
                        view: WebView,
                        request: WebResourceRequest,
                    ): WebResourceResponse = source.response(request.url, request.method)

                    override fun shouldOverrideUrlLoading(
                        view: WebView,
                        request: WebResourceRequest,
                    ): Boolean = true

                    override fun onRenderProcessGone(
                        view: WebView,
                        detail: RenderProcessGoneDetail,
                    ): Boolean {
                        dispose()
                        showMessage(R.string.office_viewer_stopped)
                        return true
                    }
                }
                container.addView(
                    reader,
                    FrameLayout.LayoutParams(
                        FrameLayout.LayoutParams.MATCH_PARENT,
                        FrameLayout.LayoutParams.MATCH_PARENT,
                    ),
                )
            }
            webView?.loadUrl(url.toString())
        } catch (_: RuntimeException) {
            dispose()
            showMessage(R.string.office_viewer_unavailable)
        }
    }

    private fun showMessage(message: Int) {
        container.addView(TextView(container.context).apply {
            setText(message)
            gravity = Gravity.CENTER
            setPadding(32, 32, 32, 32)
        }, FrameLayout.LayoutParams(
            FrameLayout.LayoutParams.MATCH_PARENT,
            FrameLayout.LayoutParams.MATCH_PARENT,
        ))
    }

    override fun getView(): View = container

    override fun dispose() {
        webView?.let {
            container.removeView(it)
            it.destroy()
        }
        webView = null
    }
}

internal class OfficeDocumentSource(private val context: Context, private val file: File?) {
    companion object {
        private const val HOST = "arcpdf-office.invalid"
        const val ORIGIN = "https://$HOST"
        private const val MAX_BYTES = 32L * 1024 * 1024
        private const val CSP = "default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; " +
            "worker-src 'self'; connect-src 'self'; frame-src 'self'; " +
            "style-src 'self' 'unsafe-inline'; img-src data:; font-src data:; " +
            "base-uri 'none'; form-action 'none'"
        private val formats = setOf("doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt")
        private val assets = mapOf(
            "/viewer.html" to "text/html",
            "/viewer.css" to "text/css",
            "/viewer.js" to "text/javascript",
            "/worker.js" to "text/javascript",
            "/engine/index.js" to "text/javascript",
            "/engine/odr-core.mjs" to "text/javascript",
            "/engine/odr-core.wasm" to "application/wasm",
        )
    }

    fun response(uri: Uri, method: String): WebResourceResponse {
        // A response is returned for every request, so WebView never falls back
        // to fetching a URL from a document or the bundled renderer.
        if (method != "GET" || uri.scheme != "https" || uri.host != HOST ||
            uri.port != -1 || uri.userInfo != null
        ) {
            return status(403, "Forbidden")
        }

        val path = uri.encodedPath ?: return status(404, "Not Found")
        return try {
            if (path == "/document") serveDocument() else serveAsset(path)
        } catch (_: IOException) {
            status(404, "Not Found")
        } catch (_: SecurityException) {
            status(403, "Forbidden")
        }
    }

    private fun serveAsset(path: String): WebResourceResponse {
        val mime = assets[path] ?: return status(404, "Not Found")
        return WebResourceResponse(
            mime, if (mime.startsWith("text/")) "UTF-8" else null,
            200, "OK", mapOf("Content-Security-Policy" to CSP),
            context.assets.open("office$path"),
        )
    }

    private fun serveDocument(): WebResourceResponse {
        val selected = file?.canonicalFile ?: return status(404, "Not Found")
        val extension = file.extension.lowercase(Locale.ROOT)
        if (extension !in formats || !selected.isFile) return status(404, "Not Found")
        if (selected.length() > MAX_BYTES) return status(413, "Content Too Large")

        return WebResourceResponse(
            "application/octet-stream", null, 200, "OK",
            mapOf("X-Document-Format" to extension, "Cache-Control" to "no-store"),
            selected.inputStream(),
        )
    }

    private fun status(code: Int, reason: String) = WebResourceResponse(
        "text/plain", "UTF-8", code, reason, emptyMap(), ByteArrayInputStream(ByteArray(0)),
    )
}
