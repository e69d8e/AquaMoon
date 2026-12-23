package com.aquamoon.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import androidx.core.content.FileProvider
import com.aquamoon.app.notification.CustomNotificationActionReceiver
import com.aquamoon.app.notification.CustomNotificationManager
import com.aquamoon.app.notification.DownloadNotificationManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    private var customNotificationManager: CustomNotificationManager? = null
    private var downloadNotificationManager: DownloadNotificationManager? = null
    private var methodChannel: MethodChannel? = null
    private var updaterChannel: MethodChannel? = null
    private var downloadsChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        createNotificationChannels()
        customNotificationManager = CustomNotificationManager(this)
        downloadNotificationManager = DownloadNotificationManager(this)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aquamoon.app/custom_notification")
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "update" -> {
                    val title = call.argument<String>("title") ?: "水月音"
                    val artist = call.argument<String>("artist") ?: "禅意音乐"
                    val albumArtPath = call.argument<String>("albumArtUri")
                    val isPlaying = call.argument<Boolean>("isPlaying") ?: false
                    val positionMs = (call.argument<Number>("positionMs"))?.toLong() ?: 0L
                    val durationMs = (call.argument<Number>("durationMs"))?.toLong() ?: 0L
                    customNotificationManager?.showOrUpdate(title, artist, albumArtPath, isPlaying, positionMs, durationMs)
                    result.success(true)
                }
                "cancel" -> {
                    customNotificationManager?.cancel()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }

        // 应用内更新：下载完成的 APK 通过 FileProvider 拉起系统安装器。
        updaterChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aquamoon.app/updater")
        updaterChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "缺少 APK 路径", null)
                    } else {
                        result.success(installApk(File(path)))
                    }
                }
                "canInstallPackages" -> {
                    result.success(canRequestPackageInstalls())
                }
                "getSupportedAbis" -> {
                    result.success(Build.SUPPORTED_ABIS.toList())
                }
                else -> result.notImplemented()
            }
        }

        // 下载完成后的媒体库登记：Flutter 侧用 dart:io 直接写文件，
        // MediaStore 不会自动索引，需要主动触发一次扫描。
        downloadsChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.aquamoon.app/downloads")
        downloadsChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "scanAudioFile" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.success(false)
                    } else {
                        try {
                            MediaScannerConnection.scanFile(this, arrayOf(path), arrayOf("audio/*")) { _, uri ->
                                runOnUiThread { result.success(uri != null) }
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                }
                "updateDownloadNotification" -> {
                    try {
                        downloadNotificationManager?.showOrUpdate(
                            title = call.argument<String>("title") ?: "QQ 音乐下载",
                            text = call.argument<String>("text") ?: "",
                            isActive = call.argument<Boolean>("isActive") ?: true,
                            progressPercent = call.argument<Number>("progressPercent")?.toInt(),
                        )
                        result.success(true)
                    } catch (e: Exception) {
                        // 通知权限或系统服务异常不应传导到 Flutter 下载队列。
                        result.success(false)
                    }
                }
                "cancelDownloadNotification" -> {
                    try {
                        downloadNotificationManager?.cancel()
                        result.success(true)
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        CustomNotificationActionReceiver.onActionListener = { action ->
            runOnUiThread {
                when (action) {
                    CustomNotificationActionReceiver.ACTION_PLAY_PAUSE -> methodChannel?.invokeMethod("onPlayPause", null)
                    CustomNotificationActionReceiver.ACTION_PREV -> methodChannel?.invokeMethod("onPrev", null)
                    CustomNotificationActionReceiver.ACTION_NEXT -> methodChannel?.invokeMethod("onNext", null)
                    CustomNotificationActionReceiver.ACTION_CLOSE -> methodChannel?.invokeMethod("onClose", null)
                }
            }
        }
    }

    private fun canRequestPackageInstalls(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()

    /// 拉起 APK 安装界面。返回结果描述供 Flutter 侧提示：
    /// "installed" 已拉起安装器；"permission" 跳转了未知来源授权页。
    private fun installApk(apkFile: File): String {
        if (!canRequestPackageInstalls()) {
            val intent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            )
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(intent)
            return "permission"
        }

        val uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            apkFile
        )
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(intent)
        return "installed"
    }

    private fun createNotificationChannels() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

            // 彻底清理旧的低优先级渠道
            notificationManager.deleteNotificationChannel("com.aquamoon.app.channel.audio")

            // 创建原生播放渠道
            val channelId = "com.aquamoon.app.channel.playback"
            val channelName = "播放控制"
            val channelDescription = "音乐后台播放控制、锁屏与通知栏操作"
            val importance = NotificationManager.IMPORTANCE_HIGH

            val channel = NotificationChannel(channelId, channelName, importance).apply {
                description = channelDescription
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(null, null)
                enableVibration(false)
            }

            notificationManager.createNotificationChannel(channel)
        }
    }
}
