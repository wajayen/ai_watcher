package com.duanju.duanju_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

class LanConnectionService : Service() {
    companion object {
        private val waiting = mutableListOf<(Exception?) -> Unit>()
        private var active = false
        fun start(context: Context, complete: (Exception?) -> Unit) {
            if (active) {
                complete(null)
                return
            }
            waiting.add(complete)
            try {
                androidx.core.content.ContextCompat.startForegroundService(
                    context, Intent(context, LanConnectionService::class.java))
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                    if (waiting.remove(complete)) {
                        complete(IllegalStateException("區網背景服務啟動逾時"))
                        if (!active) context.stopService(Intent(context, LanConnectionService::class.java))
                    }
                }, 10000)
            } catch (error: Exception) {
                waiting.remove(complete)
                complete(error)
            }
        }
        private fun ready(error: Exception?) {
            val callbacks = waiting.toList()
            waiting.clear()
            callbacks.forEach { it(error) }
        }
    }
    private var cpuLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager.createNotificationChannel(NotificationChannel(
                    "watcher_lan", "區網裝置互聯", NotificationManager.IMPORTANCE_LOW
                ))
            }
            val launch = packageManager.getLaunchIntentForPackage(packageName)
            val pending = launch?.let {
                PendingIntent.getActivity(this, 2408, it,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            }
            val notification = NotificationCompat.Builder(this, "watcher_lan")
                .setSmallIcon(R.drawable.app_icon)
                .setContentTitle("觀影者 · 區網互聯")
                .setContentText("保持裝置連線，可播放彼此已下載的影片")
                .setContentIntent(pending)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .build()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(2408, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(2408, notification)
            }
            if (cpuLock?.isHeld != true) {
                cpuLock = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                    .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "watcher:lan").apply {
                        setReferenceCounted(false)
                        acquire()
                    }
            }
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            if (wifiLock?.isHeld != true) {
                wifiLock = wifi.createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "watcher:lan").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
            if (multicastLock?.isHeld != true) {
                multicastLock = wifi.createMulticastLock("watcher:lan-discovery").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
            active = true
            ready(null)
        } catch (error: Exception) {
            active = false
            ready(error)
            android.util.Log.e("WatcherLAN", "LAN service failed", error)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        active = false
        ready(IllegalStateException("區網背景服務已停止"))
        runCatching { multicastLock?.let { if (it.isHeld) it.release() } }
        runCatching { wifiLock?.let { if (it.isHeld) it.release() } }
        runCatching { cpuLock?.let { if (it.isHeld) it.release() } }
        multicastLock = null
        wifiLock = null
        cpuLock = null
        super.onDestroy()
    }
}
