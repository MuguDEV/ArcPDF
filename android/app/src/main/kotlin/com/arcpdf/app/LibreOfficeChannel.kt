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
        val result = pending.remove(message.arg1)?.result
        val preview = message.data.getString("preview")
        val error = message.data.getString("error")
        when {
            result == null -> discardOfficePreview(app.cacheDir, preview)
            preview != null -> result.success(preview)
            else -> result.error(error ?: "conversion", null, null)
        }
        true
    })
    private var bound = false
    private var remote: Messenger? = null
    private var requestId = 0

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "convert" -> {
                    val args = Bundle().apply {
                        putString("path", call.argument<String>("path"))
                        putString("password", call.argument<String>("password"))
                    }
                    val id = ++requestId
                    pending[id] = Pending(args, result)
                    if (remote != null) {
                        send(id, args)
                    } else if (!bound) {
                        bound = app.bindService(
                            Intent(app, LibreOfficeService::class.java), this, Context.BIND_AUTO_CREATE,
                        )
                        if (!bound) failPending()
                    }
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
        pending.toMap().forEach { (id, request) -> send(id, request.data) }
    }

    override fun onServiceDisconnected(component: ComponentName) = failPending()
    override fun onBindingDied(component: ComponentName) = failPending()
    override fun onNullBinding(component: ComponentName) = failPending()

    private fun send(id: Int, args: Bundle) {
        try {
            remote?.send(Message.obtain(null, 0, id, 0).apply {
                data = args
                replyTo = replies
            })
        } catch (_: RemoteException) {
            failPending()
        }
    }

    private fun failPending() {
        if (bound) app.unbindService(this)
        bound = false
        remote = null
        val outstanding = pending.values.toList()
        pending.clear()
        outstanding.forEach { it.result.error("engine", null, null) }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        failPending()
    }

    private data class Pending(val data: Bundle, val result: MethodChannel.Result)
}
