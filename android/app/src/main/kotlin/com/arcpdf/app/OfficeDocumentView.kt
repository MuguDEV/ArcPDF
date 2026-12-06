package com.arcpdf.app

import android.content.Context
import android.graphics.Color
import android.net.Uri
import android.view.View
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebMessage
import android.webkit.WebMessagePort
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.util.Locale
import org.json.JSONObject

internal class OfficeDocumentViewFactory(private val messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        val arguments = args as? Map<*, *>
        val path = arguments?.get("path") as? String
        val channel = MethodChannel(messenger, "com.arcpdf.app/office_document/$viewId")
        return OfficeDocumentView(context, path?.let(::File), arguments?.get("dark") == true, channel)
    }
}

private class OfficeDocumentView(
    context: Context,
    file: File?,
    dark: Boolean,
    private val channel: MethodChannel,
) : PlatformView {
    private val container = FrameLayout(context)
    private val source = OfficeDocumentSource(context, file)
    private val origin = Uri.parse(OfficeDocumentSource.ORIGIN)
    private val startUrl = origin.buildUpon()
        .appendPath("viewer.html")
        .appendQueryParameter("theme", if (dark) "dark" else "light")
        .build().toString()
    private var webView: WebView? = null
    private var port: WebMessagePort? = null

    init {
        try {
            val reader = WebView(context)
            webView = reader
            reader.setBackgroundColor(if (dark) Color.BLACK else Color.WHITE)
            reader.settings.apply {
                javaScriptEnabled = true
                allowFileAccess = false
                allowContentAccess = false
                setSupportZoom(true)
                builtInZoomControls = true
                displayZoomControls = false
            }
            reader.setFindListener { activeMatch, matches, finished ->
                if (finished) {
                    channel.invokeMethod("matches", mapOf("index" to activeMatch, "count" to matches))
                }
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

                override fun onPageFinished(view: WebView, url: String) {
                    if (url != startUrl || view !== webView || port != null) return
                    val ports = view.createWebMessageChannel()
                    port = ports[0]
                    ports[0].setWebMessageCallback(object : WebMessagePort.WebMessageCallback() {
                        override fun onMessage(port: WebMessagePort, message: WebMessage) {
                            if (port === this@OfficeDocumentView.port) {
                                channel.invokeMethod("document", message.data)
                            }
                        }
                    })
                    // Only the trusted top-level viewer receives the port. The
                    // generated document is in a separate, script-free sandbox.
                    view.postWebMessage(WebMessage("office-viewer", arrayOf(ports[1])), origin)
                }

                override fun onRenderProcessGone(
                    view: WebView,
                    detail: RenderProcessGoneDetail,
                ): Boolean {
                    destroyReader()
                    reportFailure(R.string.office_viewer_stopped)
                    return true
                }
            }
            container.addView(reader, FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT,
                FrameLayout.LayoutParams.MATCH_PARENT,
            ))
        } catch (_: RuntimeException) {
            destroyReader()
        }
        channel.setMethodCallHandler { call, result ->
            val reader = webView
            when (call.method) {
                "start" -> if (reader == null) {
                    reportFailure(R.string.office_viewer_unavailable)
                } else {
                    reader.loadUrl(startUrl)
                }
                "render" -> send("render", "position", call.arguments as? Int)
                "unlock" -> send("unlock", "password", call.arguments as? String)
                "find" -> {
                    val query = call.arguments as? String
                    if (query.isNullOrEmpty()) reader?.clearMatches() else reader?.findAllAsync(query)
                }
                "findNext" -> reader?.findNext(call.arguments == true)
                "zoom" -> reader?.zoomBy(if (call.arguments == true) 1.25f else 0.8f)
                else -> {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
            }
            result.success(null)
        }
    }

    private fun send(type: String, key: String, value: Any?) {
        if (value == null) return
        port?.postMessage(WebMessage(JSONObject().put("type", type).put(key, value).toString()))
    }

    private fun reportFailure(message: Int) {
        channel.invokeMethod("document", JSONObject().put("type", "error")
            .put("message", container.context.getString(message)).toString())
    }

    override fun getView(): View = container

    private fun destroyReader() {
        port?.close()
        port = null
        webView?.let {
            container.removeView(it)
            it.destroy()
        }
        webView = null
    }

    override fun dispose() {
        channel.setMethodCallHandler(null)
        destroyReader()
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
