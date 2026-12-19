package com.hashare.hashare

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import androidx.core.content.ContextCompat

class ShareForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "hashare_service_channel"
        const val NOTIFICATION_ID = 5684
        private const val ACTION_START = "com.hashare.hashare.START"
        private const val ACTION_STOP = "com.hashare.hashare.STOP"
        private const val START_TIMEOUT_MS = 20_000L
        private const val KEY_SHARING_ENABLED = "sharing_enabled"

        var isServiceRunning = false
            private set
        var isServiceRequested = false
            private set
        private var startPending = false
        private var activeService: ShareForegroundService? = null

        fun startForActivity(context: Context, explicitLaunch: Boolean) {
            if (explicitLaunch || sharingPrefs(context).getBoolean(KEY_SHARING_ENABLED, true)) {
                requestStart(context)
            }
        }

        private fun sharingPrefs(context: Context) =
            context.getSharedPreferences(SharePlatform.PREFS_NAME, Context.MODE_PRIVATE)

        fun requestStart(context: Context): Boolean {
            if (isServiceRequested) return true
            if (!startPending) {
                val intent = Intent(context, ShareForegroundService::class.java).setAction(ACTION_START)
                try {
                    ContextCompat.startForegroundService(context, intent)
                } catch (_: RuntimeException) {
                    return false
                }
                startPending = true
            }
            isServiceRequested = true
            sharingPrefs(context).edit().putBoolean(KEY_SHARING_ENABLED, true).apply()
            ShareTileService.requestSync(context)
            return true
        }

        fun requestStop(context: Context): Boolean {
            sharingPrefs(context).edit().putBoolean(KEY_SHARING_ENABLED, false).apply()
            return stopService(context)
        }

        private fun stopService(context: Context): Boolean {
            isServiceRequested = false
            val service = activeService
            if (service != null) {
                service.stopSharing()
            } else {
                startPending = false
                context.stopService(Intent(context, ShareForegroundService::class.java))
                ShareTileService.requestSync(context)
            }
            return true
        }

        fun reportCoreState(running: Boolean, deviceName: String, port: Int, error: Int) {
            val service = activeService ?: return
            if (!isServiceRequested) return
            if (running) {
                service.mainHandler.removeCallbacks(service.startTimedOut)
                isServiceRunning = true
                service.getSystemService(NotificationManager::class.java)
                    .notify(NOTIFICATION_ID, service.buildNotification(deviceName, port))
                ShareTileService.requestSync(service)
            } else if (error != 0) {
                ShareEngine.platform.postTransferNotification("启动互传失败", "错误码 $error", true, "")
                service.failStart()
            }
        }
    }

    private var multicastLock: WifiManager.MulticastLock? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val reportLanChange = Runnable { ShareEngine.notifyLanChanged() }
    private var lanCallbackRegistered = false
    private val lanCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = queueLanChange()

        override fun onLost(network: Network) = queueLanChange()

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) =
            queueLanChange()
    }
    private val startTimedOut = Runnable {
        if (activeService === this && isServiceRequested && !isServiceRunning) {
            ShareEngine.platform.postTransferNotification("启动互传失败", "服务启动超时", true, "")
            failStart()
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        createChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            requestStop(this)
            stopSelf()
            return START_NOT_STICKY
        }

        startPending = false
        if (intent == null) {
            isServiceRequested = sharingPrefs(this).getBoolean(KEY_SHARING_ENABLED, false)
        }
        activeService = this
        val notification = buildNotification()
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(
                    NOTIFICATION_ID,
                    notification,
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
                )
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
        } catch (_: RuntimeException) {
            failStart()
            return START_NOT_STICKY
        }
        if (!isServiceRequested) {
            stopSharing()
            return START_NOT_STICKY
        }
        acquireLocks()
        try {
            ShareEngine.get(this)
            ShareEngine.setCoreEnabled(true)
            watchLanChanges()
            mainHandler.postDelayed(startTimedOut, START_TIMEOUT_MS)
        } catch (_: RuntimeException) {
            failStart()
            return START_NOT_STICKY
        }
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (activeService === this) stopService(this)
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(startTimedOut)
        stopWatchingLanChanges()
        if (activeService === this) {
            activeService = null
            isServiceRunning = false
            if (!startPending) isServiceRequested = false
            ShareEngine.setCoreEnabled(false)
            ShareTileService.requestSync(this)
        }
        releaseLocks()
        super.onDestroy()
    }

    private fun stopSharing() {
        mainHandler.removeCallbacks(startTimedOut)
        isServiceRunning = false
        ShareEngine.setCoreEnabled(false)
        stopWatchingLanChanges()
        releaseLocks()
        stopForeground(STOP_FOREGROUND_REMOVE)
        ShareTileService.requestSync(this)
        stopSelf()
    }

    private fun failStart() {
        isServiceRequested = false
        stopSharing()
    }

    private fun queueLanChange() {
        if (!isServiceRequested) return
        mainHandler.removeCallbacks(reportLanChange)
        mainHandler.postDelayed(reportLanChange, 180)
    }

    private fun watchLanChanges() {
        if (lanCallbackRegistered) return
        val manager = getSystemService(ConnectivityManager::class.java) ?: return
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        lanCallbackRegistered = runCatching {
            manager.registerNetworkCallback(request, lanCallback, mainHandler)
        }.isSuccess
    }

    private fun stopWatchingLanChanges() {
        mainHandler.removeCallbacks(reportLanChange)
        if (lanCallbackRegistered) {
            lanCallbackRegistered = false
            runCatching {
                getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(lanCallback)
            }
        }
    }

    @SuppressLint("WakelockTimeout")
    private fun acquireLocks() {
        try {
            if (multicastLock == null) {
                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
                multicastLock = wifi?.createMulticastLock("hAshare_discovery")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (multicastLock?.isHeld == false) {
                multicastLock?.acquire()
            }
        } catch (_: Throwable) {
        }

        try {
            if (wakeLock == null) {
                val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                wakeLock = pm?.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "hAshare::ServiceWakeLock")?.apply {
                    setReferenceCounted(false)
                }
            }
            if (wakeLock?.isHeld == false) {
                // Keep the CPU available until the user switches off the sharing service.
                wakeLock?.acquire()
            }
        } catch (_: Throwable) {
        }
    }

    private fun releaseLocks() {
        try {
            if (multicastLock?.isHeld == true) multicastLock?.release()
        } catch (_: Throwable) {
        }
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
        } catch (_: Throwable) {
        }
    }

    private fun createChannel() {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            "HiShare 局域网快传服务",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "保持局域网设备发现与文件接收连接在线"
            setShowBadge(false)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(deviceName: String? = null, port: Int = 0): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopIntent = Intent(this, ShareForegroundService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPi = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val stopAction = Notification.Action.Builder(
            null,
            "关闭互传",
            stopPi
        ).build()

        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle(if (deviceName == null) "HiShare 正在启动" else "HiShare 正在运行")
            .setContentText(deviceName?.let { "设备名：$it · 端口 $port 等待互传" })
            .setSmallIcon(R.drawable.ic_qs_hashare)
            .setContentIntent(pi)
            .addAction(stopAction)
            .setOngoing(true)
            .build()
    }
}
