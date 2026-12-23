package com.duanju.duanju_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.LinkProperties
import android.net.wifi.WifiManager
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

class LanConnectionService : Service() {
    companion object {
        private val waiting = mutableListOf<(Exception?) -> Unit>()
        private var active = false
        private var instance: LanConnectionService? = null
        private var lastSnapshot: Map<String, Any> = mapOf("active" to false)
        fun status(): Map<String, Any> = instance?.snapshot() ?: lastSnapshot
        fun mode(streaming: Boolean, discovering: Boolean) {
            instance?.applyMode(streaming, discovering)
        }
        fun start(context: Context, complete: (Exception?) -> Unit) {
            synchronized(waiting) {
                if (active) {
                    complete(null)
                    return
                }
                waiting.add(complete)
            }
            try {
                androidx.core.content.ContextCompat.startForegroundService(
                    context, Intent(context, LanConnectionService::class.java))
                android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                    val timedOut = synchronized(waiting) { waiting.remove(complete) }
                    if (timedOut) {
                        complete(IllegalStateException("區網背景服務啟動逾時"))
                        val stillInactive = synchronized(waiting) { !active }
                        if (stillInactive) context.stopService(Intent(context, LanConnectionService::class.java))
                    }
                }, 10000)
            } catch (error: Exception) {
                synchronized(waiting) { waiting.remove(complete) }
                if (error.message?.contains("mAllowStartForeground") == true) {
                    android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                        runCatching {
                            androidx.core.content.ContextCompat.startForegroundService(
                                context, Intent(context, LanConnectionService::class.java))
                        }
                    }, 2500)
                    synchronized(waiting) { waiting.add(complete) }
                    return
                }
                complete(error)
            }
        }
        private fun ready(error: Exception?) {
            val callbacks = synchronized(waiting) {
                active = error == null
                val snapshot = waiting.toList()
                waiting.clear()
                snapshot
            }
            callbacks.forEach { it(error) }
        }
    }
    private var cpuLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private var streaming = false
    private var discovering = false
    private var wifiMode: Int? = null
    private var destroyed = false
    private var networkRegistered = false
    private var networkRevision = 0L
    private val networkAddresses = mutableMapOf<Network, String>()
    private val handler = Handler(Looper.getMainLooper())
    private var observedAt = SystemClock.elapsedRealtime()
    private var cpuMs = 0L
    private var wifiMs = 0L
    private var multicastMs = 0L
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = changed(network, "available")
        override fun onLost(network: Network) = changed(network, null)
        override fun onLinkPropertiesChanged(network: Network, properties: LinkProperties) = changed(network,
            (properties.interfaceName ?: "") + properties.linkAddresses.map { it.toString() }.sorted().joinToString("|"))
    }
    private fun changed(network: Network, value: String?) {
        handler.post {
            if (destroyed) return@post
            if (value == null) {
                if (networkAddresses.remove(network) != null) networkRevision++
            } else if (networkAddresses[network] != value) {
                networkAddresses[network] = value
                networkRevision++
            }
        }
    }
    private fun observe() {
        val now = SystemClock.elapsedRealtime()
        val delta = (now - observedAt).coerceAtLeast(0)
        if (cpuLock?.isHeld == true) cpuMs += delta
        if (wifiLock?.isHeld == true) wifiMs += delta
        if (multicastLock?.isHeld == true) multicastMs += delta
        observedAt = now
    }
    private fun snapshot(): Map<String, Any> {
        observe()
        val isActive = synchronized(waiting) { active }
        return mapOf("active" to isActive, "networkRevision" to networkRevision,
            "streaming" to streaming, "discovering" to discovering,
            "cpuLockHeld" to (cpuLock?.isHeld == true), "wifiLockHeld" to (wifiLock?.isHeld == true),
            "multicastLockHeld" to (multicastLock?.isHeld == true), "cpuRequestedMs" to cpuMs,
            "wifiRequestedMs" to wifiMs, "multicastRequestedMs" to multicastMs,
            "wifiMode" to (wifiMode ?: 0))
    }
    @Suppress("DEPRECATION")
    private fun applyMode(nextStreaming: Boolean, nextDiscovering: Boolean) {
        observe()
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val desiredMode = when {
            nextStreaming && Build.VERSION.SDK_INT >= 34 -> WifiManager.WIFI_MODE_FULL_LOW_LATENCY
            nextStreaming -> WifiManager.WIFI_MODE_FULL_HIGH_PERF
            Build.VERSION.SDK_INT < Build.VERSION_CODES.Q -> WifiManager.WIFI_MODE_FULL
            else -> null
        }
        if (desiredMode != wifiMode) {
            wifiLock?.let { if (it.isHeld) it.release() }
            wifiLock = null
            wifiMode = desiredMode
            if (desiredMode != null && wifi != null) {
                wifiLock = wifi.createWifiLock(desiredMode, "watcher:lan-stream").apply {
                    setReferenceCounted(false)
                    acquire()
                }
            }
        }
        if (nextDiscovering && multicastLock?.isHeld != true && wifi != null) {
            multicastLock = wifi.createMulticastLock("watcher:lan-discovery").apply {
                setReferenceCounted(false)
                acquire()
            }
        } else if (!nextDiscovering) {
            multicastLock?.let { if (it.isHeld) it.release() }
            multicastLock = null
        }
        streaming = nextStreaming
        discovering = nextDiscovering
    }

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
            applyMode(streaming, discovering)
            if (!networkRegistered) {
                val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val request = NetworkRequest.Builder().clearCapabilities()
                    .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                    .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                    .addTransportType(NetworkCapabilities.TRANSPORT_VPN).build()
                connectivity.registerNetworkCallback(request, networkCallback)
                networkRegistered = true
            }
            instance = this
            ready(null)
        } catch (error: Exception) {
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
        destroyed = true
        observe()
        if (networkRegistered) {
            runCatching { (getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).unregisterNetworkCallback(networkCallback) }
            networkRegistered = false
        }
        ready(IllegalStateException("區網背景服務已停止"))
        runCatching { multicastLock?.let { if (it.isHeld) it.release() } }
        runCatching { wifiLock?.let { if (it.isHeld) it.release() } }
        runCatching { cpuLock?.let { if (it.isHeld) it.release() } }
        multicastLock = null
        wifiLock = null
        cpuLock = null
        streaming = false
        discovering = false
        wifiMode = null
        lastSnapshot = snapshot()
        instance = null
        super.onDestroy()
    }
}
