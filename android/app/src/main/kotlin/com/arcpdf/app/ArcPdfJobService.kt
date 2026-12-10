package com.arcpdf.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject

class ArcPdfJobService : Service() {
    companion object {
        private const val channelId = "arcpdf_operations"
        private const val notificationId = 4102
        private const val preferences = "arcpdf_job_recovery"
        private const val actionStart = "com.arcpdf.app.JOB_START"
        private const val actionUpdate = "com.arcpdf.app.JOB_UPDATE"
        private const val actionFinish = "com.arcpdf.app.JOB_FINISH"

        fun start(context: Context, jobId: String, title: String, stage: String, stagingPath: String?) {
            val intent = Intent(context, ArcPdfJobService::class.java).apply {
                action = actionStart
                putExtra("jobId", jobId)
                putExtra("title", title)
                putExtra("stage", stage)
                putExtra("stagingPath", stagingPath)
            }
            ContextCompat.startForegroundService(context, intent)
        }

        fun update(context: Context, jobId: String, stage: String, progress: Int?) {
            context.startService(Intent(context, ArcPdfJobService::class.java).apply {
                action = actionUpdate
                putExtra("jobId", jobId)
                putExtra("stage", stage)
                if (progress != null) putExtra("progress", progress)
            })
        }

        fun finish(context: Context, jobId: String) {
            context.startService(Intent(context, ArcPdfJobService::class.java).apply {
                action = actionFinish
                putExtra("jobId", jobId)
            })
        }

        fun recover(context: Context): List<Map<String, Any?>> {
            val values = context.getSharedPreferences(preferences, Context.MODE_PRIVATE)
            val serialized = values.getString("jobs", null)
            if (serialized == null) {
                if (!values.getBoolean("active", false)) return emptyList()
                return listOf(mapOf("title" to values.getString("title", null)))
            }
            val jobs = JSONArray(serialized)
            return List(jobs.length()) { index ->
                val job = jobs.getJSONObject(index)
                mapOf(
                    "title" to job.getString("title"),
                    "stagingPath" to if (job.isNull("stagingPath")) null else job.getString("stagingPath"),
                )
            }
        }

        fun clearRecovery(context: Context) {
            context.getSharedPreferences(preferences, Context.MODE_PRIVATE).edit().clear().apply()
        }
    }

    private data class JobProgress(
        val title: String,
        val stagingPath: String?,
        var stage: String,
        var progress: Int? = null,
    )

    private val jobs = linkedMapOf<String, JobProgress>()

    private fun persistJobs() {
        if (jobs.isEmpty()) {
            clearRecovery(this)
            return
        }
        val serialized = JSONArray()
        for (job in jobs.values) {
            serialized.put(JSONObject().put("title", job.title).put("stagingPath", job.stagingPath))
        }
        getSharedPreferences(preferences, Context.MODE_PRIVATE).edit()
            .putString("jobs", serialized.toString())
            .apply()
    }

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(
                NotificationChannel(
                    channelId,
                    "PDF operations",
                    NotificationManager.IMPORTANCE_LOW,
                ).apply { description = "Progress for PDF processing operations" }
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val jobId = intent?.getStringExtra("jobId")
        if (intent == null || jobId.isNullOrEmpty()) {
            if (jobs.isEmpty()) stopSelf(startId)
            return START_NOT_STICKY
        }
        when (intent.action) {
            actionStart -> {
                val job = JobProgress(
                    intent.getStringExtra("title") ?: "ArcPDF operation",
                    intent.getStringExtra("stagingPath"),
                    intent.getStringExtra("stage") ?: "Preparing…",
                )
                jobs[jobId] = job
                persistJobs()
                startForeground(notificationId, notification(job))
            }
            actionUpdate -> {
                val job = jobs[jobId]
                if (job == null) {
                    if (jobs.isEmpty()) stopSelf(startId)
                    return START_NOT_STICKY
                }
                job.stage = intent.getStringExtra("stage") ?: job.stage
                job.progress = if (intent.hasExtra("progress")) {
                    intent.getIntExtra("progress", 0).coerceIn(0, 100)
                } else null
                if (job === jobs.values.last()) {
                    getSystemService(NotificationManager::class.java)
                        .notify(notificationId, notification(job))
                }
            }
            actionFinish -> {
                jobs.remove(jobId)
                persistJobs()
                val remaining = jobs.values.lastOrNull()
                if (remaining == null) {
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    stopSelf(startId)
                } else {
                    getSystemService(NotificationManager::class.java)
                        .notify(notificationId, notification(remaining))
                }
            }
        }
        return START_NOT_STICKY
    }

    private fun notification(job: JobProgress): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = PendingIntent.getActivity(
            this,
            0,
            launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = NotificationCompat.Builder(this, channelId)
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setContentTitle(job.title)
            .setContentText(job.stage)
            .setContentIntent(pending)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
        val value = job.progress
        if (value == null) builder.setProgress(0, 0, true)
        else builder.setProgress(100, value, false)
        return builder.build()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
