package com.arcpdf.app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.RemoteException
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

internal class LibreOfficeChannel(context: Context, messenger: BinaryMessenger) : ServiceConnection {
    private val app = context.applicationContext
    private val channel = MethodChannel(messenger, "com.arcpdf.app/libreoffice")
    private val pending = mutableMapOf<Int, Pending>()
    private val replies = Messenger(Handler(Looper.getMainLooper()) { message ->
        if (message.what == OFFICE_CANCEL) {
            if (message.arg2 == 0) {
                restarting = false
                sendWaiting()
            }
            return@Handler true
        }
        val request = pending.remove(message.arg1)
        val result = request?.result
        val preview = message.data.getString("preview")
        val error = message.data.getString("error")
        val sheet = message.data.getString("sheetPath")
        when {
            result == null -> discardOfficePreview(app.cacheDir, preview ?: sheet)
            sheet != null -> result.success(mapOf(
                "path" to sheet,
                "names" to message.data.getStringArrayList("sheetNames"),
            ))
            preview != null -> result.success(preview)
            else -> result.error(error ?: "conversion", null, null)
        }
        true
    })
    private var bound = false
    private var restarting = false
    private var remote: Messenger? = null
    private var requestId = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "convert", "sheet" -> {
                    val args = Bundle().apply {
                        putString("path", call.argument<String>("path"))
                        putString("password", call.argument<String>("password"))
                        if (call.method == "sheet") putInt("sheet", call.argument<Int>("index") ?: 0)
                    }
                    val id = ++requestId
                    pending[id] = Pending(args, result, call.argument<String>("ticket"))
                    if (!restarting) {
                        if (remote != null) sendWaiting()
                        else bindIfNeeded()
                    }
                }
                "cancel" -> {
                    val ticket = call.arguments as? String
                    val entry = pending.entries.firstOrNull { ticket != null && it.value.ticket == ticket }
                    if (entry != null) {
                        val id = entry.key
                        pending.remove(id)?.result?.error("cancelled", null, null)
                        try {
                            remote?.let { worker ->
                                restarting = true
                                worker.send(Message.obtain(null, OFFICE_CANCEL, id, 0).apply {
                                    replyTo = replies
                                })
                            }
                        } catch (_: RemoteException) {
                            failPending()
                        }
                    }
                    result.success(null)
                }
                "discard" -> {
                    discardOfficePreview(app.cacheDir, call.arguments as? String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun onServiceConnected(component: ComponentName, binder: IBinder) {
        remote = Messenger(binder)
        restarting = false
        sendWaiting()
    }

    override fun onServiceDisconnected(component: ComponentName) = handleDisconnect()
    override fun onBindingDied(component: ComponentName) = handleDisconnect()

    private fun handleDisconnect() {
        if (!restarting) {
            failPending()
            return
        }
        unbind()
        restarting = false
        pending.values.forEach { it.sent = false }
        if (pending.isNotEmpty()) bindIfNeeded()
    }

    private fun bindIfNeeded() {
        if (bound) return
        bound = app.bindService(Intent(app, LibreOfficeService::class.java), this, Context.BIND_AUTO_CREATE)
        if (!bound) failPending()
    }

    private fun sendWaiting() {
        for ((id, request) in pending.toMap()) {
            if (!request.sent && remote != null) {
                request.sent = true
                send(id, request.data)
            }
        }
    }
    override fun onNullBinding(component: ComponentName) = failPending()

    private fun send(id: Int, args: Bundle) {
        try {
            remote?.send(Message.obtain(null, OFFICE_CONVERT, id, 0).apply {
                data = args
                replyTo = replies
            })
        } catch (_: RemoteException) {
            failPending()
        }
    }

    private fun unbind() {
        if (bound) app.unbindService(this)
        bound = false
        remote = null
    }

    private fun failPending() {
        unbind()
        restarting = false
        val outstanding = pending.values.toList()
        pending.clear()
        outstanding.forEach { it.result.error("engine", null, null) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        failPending()
    }

    private data class Pending(
        val data: Bundle,
        val result: MethodChannel.Result,
        val ticket: String?,
        var sent: Boolean = false,
    )
}
