package com.aquamoon.app.notification

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.os.Build
import androidx.core.app.NotificationCompat

/** QQ 音乐队列共用的一条低打扰下载通知。 */
class DownloadNotificationManager(private val context: Context) {
    companion object {
        const val CHANNEL_ID = "com.aquamoon.app.channel.downloads"
        const val NOTIFICATION_ID = 2002
        private const val CHANNEL_NAME = "下载进度"
        private const val CHANNEL_DESCRIPTION = "QQ 音乐批量下载的聚合进度与结果"
        private const val PROGRESS_MAX = 100
        private const val FINISHED_TIMEOUT_MS = 5_000L
    }

    private val notificationManager =
        context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

    init {
        createChannel()
    }

    fun showOrUpdate(
        title: String,
        text: String,
        isActive: Boolean,
        progressPercent: Int?,
    ) {
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(
                if (isActive) android.R.drawable.stat_sys_download
                else android.R.drawable.stat_sys_download_done
            )
            .setContentTitle(title.ifBlank { "QQ 音乐下载" })
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setOnlyAlertOnce(true)
            .setSound(null)
            .setVibrate(null)
            .setOngoing(isActive)
            .setAutoCancel(!isActive)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(
                if (isActive) NotificationCompat.CATEGORY_PROGRESS
                else NotificationCompat.CATEGORY_STATUS
            )

        if (isActive) {
            builder.setProgress(
                PROGRESS_MAX,
                progressPercent?.coerceIn(0, PROGRESS_MAX) ?: 0,
                progressPercent == null,
            )
        } else {
            builder.setProgress(0, 0, false)
            // 完成汇总短暂保留，既无需用户手动清理，也允许点按即消失。
            builder.setTimeoutAfter(FINISHED_TIMEOUT_MS)
        }

        notificationManager.notify(NOTIFICATION_ID, builder.build())
    }

    fun cancel() {
        notificationManager.cancel(NOTIFICATION_ID)
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_LOW,
            ).apply {
                description = CHANNEL_DESCRIPTION
                setShowBadge(false)
                setSound(null, null)
                enableVibration(false)
            }
            notificationManager.createNotificationChannel(channel)
        }
    }
}
