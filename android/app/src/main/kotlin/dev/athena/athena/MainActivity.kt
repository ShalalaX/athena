package dev.athena.athena

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.view.Display
import androidx.core.app.NotificationCompat
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "dev.athena.athena/morphe"
        private const val DOWNLOAD_CHANNEL_ID = "athena_downloads_complete"
        private const val DOWNLOAD_PROGRESS_CHANNEL_ID = "athena_downloads_progress"
    }

    private var methodChannel: MethodChannel? = null
    private var initialDeepLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Android 15+ edge-to-edge compatibility (Morphe navigation bar inset fix)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        super.onCreate(savedInstanceState)
        initialDeepLink = intent?.dataString
        ensureNotificationChannels()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val uri = intent.dataString ?: return
        methodChannel?.invokeMethod("onDeepLink", uri)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "setHighRefreshRate" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: true
                        val appliedHz = applyHighRefreshRate(enabled)
                        result.success(appliedHz)
                    }
                    "showDownloadCompleteNotification" -> {
                        val title = call.argument<String>("title") ?: "Download complete"
                        val body = call.argument<String>("body") ?: "Saved media to Athena"
                        val visible = call.argument<Boolean>("visible") ?: true
                        showDownloadNotification(title, body, visible)
                        result.success(true)
                    }
                    "getInitialDeepLink" -> {
                        val link = initialDeepLink
                        initialDeepLink = null
                        result.success(link)
                    }
                    "isOnWifi" -> {
                        result.success(checkIsOnWifi())
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun checkIsOnWifi(): Boolean {
        return try {
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                val active = cm.activeNetwork ?: return false
                val caps = cm.getNetworkCapabilities(active) ?: return false
                caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
            } else {
                @Suppress("DEPRECATION")
                cm.activeNetworkInfo?.type == ConnectivityManager.TYPE_WIFI
            }
        } catch (_: Throwable) {
            false
        }
    }

    private fun applyHighRefreshRate(enabled: Boolean): Double {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return 60.0
        }
        val params = window.attributes
        if (!enabled) {
            params.preferredDisplayModeId = 0
            window.attributes = params
            return 60.0
        }

        @Suppress("DEPRECATION")
        val currentDisplay: Display? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            windowManager.defaultDisplay
        }

        val bestMode = currentDisplay?.supportedModes?.maxByOrNull { it.refreshRate }
        if (bestMode != null) {
            params.preferredDisplayModeId = bestMode.modeId
            window.attributes = params
            return bestMode.refreshRate.toDouble()
        }
        return 60.0
    }

    private fun ensureNotificationChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        val completeChannel = NotificationChannel(
            DOWNLOAD_CHANNEL_ID,
            "Completed Downloads",
            NotificationManager.IMPORTANCE_DEFAULT
        ).apply {
            description = "Visible notifications when Athena finishes saving media"
        }

        val progressChannel = NotificationChannel(
            DOWNLOAD_PROGRESS_CHANNEL_ID,
            "Download Progress",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "Quiet notifications while downloading media"
            setSound(null, null)
        }

        manager.createNotificationChannel(completeChannel)
        manager.createNotificationChannel(progressChannel)
    }

    private fun showDownloadNotification(title: String, body: String, visible: Boolean) {
        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val channelId = if (visible) DOWNLOAD_CHANNEL_ID else DOWNLOAD_PROGRESS_CHANNEL_ID
            val priority = if (visible) {
                NotificationCompat.PRIORITY_DEFAULT
            } else {
                NotificationCompat.PRIORITY_LOW
            }
            val notification = NotificationCompat.Builder(this, channelId)
                .setSmallIcon(R.mipmap.ic_launcher)
                .setContentTitle(title)
                .setContentText(body)
                .setAutoCancel(true)
                .setPriority(priority)
                .build()
            manager.notify((System.currentTimeMillis() and 0x7FFFFFFF).toInt(), notification)
        } catch (_: Throwable) {
            // Fail open if POST_NOTIFICATIONS permission is not granted yet.
        }
    }
}
