package com.duanju.duanju_app

import io.flutter.embedding.android.FlutterActivity
import android.app.UiModeManager
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.net.Uri
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var castMulticastLock: android.net.wifi.WifiManager.MulticastLock? = null
    private var castWifiLock: android.net.wifi.WifiManager.WifiLock? = null
    private var castCpuLock: PowerManager.WakeLock? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "deviceInfo") {
                    val mode = getSystemService(Context.UI_MODE_SERVICE) as UiModeManager
                    val television = mode.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                        packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
                    val version = packageManager.getPackageInfo(packageName, 0).versionName
                    result.success(mapOf("television" to television, "version" to version))
                } else if (call.method == "systemProxy") {
                    val connection = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                    val proxy = connection.defaultProxy
                    val host = proxy?.host.orEmpty()
                    val address = if (host.isNotEmpty() && (proxy?.port ?: 0) > 0) {
                        "http://${if (host.contains(':')) "[$host]" else host}:${proxy!!.port}"
                    } else ""
                    result.success(mapOf("http" to address, "https" to address,
                        "bypass" to (proxy?.exclusionList?.toList() ?: emptyList<String>()),
                        "pac" to (proxy != null && proxy.pacFileUrl != Uri.EMPTY)))
                } else if (call.method == "castMulticastLock") {
                    val enabled = call.argument<Boolean>("enabled") == true
                    val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager
                    if (enabled) {
                        if (castMulticastLock?.isHeld != true) {
                            castMulticastLock = wifi.createMulticastLock("watcher-cast-discovery").apply {
                                setReferenceCounted(false)
                                acquire()
                            }
                        }
                    } else {
                        castMulticastLock?.let { lock ->
                            if (lock.isHeld) lock.release()
                        }
                        castMulticastLock = null
                    }
                    result.success(null)
                } else if (call.method == "castWifiLock") {
                    val enabled = call.argument<Boolean>("enabled") == true
                    val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as android.net.wifi.WifiManager
                    if (enabled) {
                        if (castWifiLock?.isHeld != true) {
                            val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                                android.net.wifi.WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                            } else {
                                android.net.wifi.WifiManager.WIFI_MODE_FULL
                            }
                            castWifiLock = wifi.createWifiLock(mode, "watcher-active-cast").apply {
                                setReferenceCounted(false)
                                acquire()
                            }
                        }
                    } else {
                        castWifiLock?.let { lock ->
                            if (lock.isHeld) lock.release()
                        }
                        castWifiLock = null
                    }
                    result.success(null)
                } else if (call.method == "castCpuLock") {
                    val enabled = call.argument<Boolean>("enabled") == true
                    val power = applicationContext.getSystemService(Context.POWER_SERVICE) as PowerManager
                    if (enabled) {
                        if (castCpuLock?.isHeld != true) {
                            castCpuLock = power.newWakeLock(
                                PowerManager.PARTIAL_WAKE_LOCK,
                                "watcher:active-cast",
                            ).apply {
                                setReferenceCounted(false)
                                acquire()
                            }
                        }
                    } else {
                        castCpuLock?.let { lock ->
                            if (lock.isHeld) lock.release()
                        }
                        castCpuLock = null
                    }
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        castMulticastLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        castMulticastLock = null
        castWifiLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        castWifiLock = null
        castCpuLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
        castCpuLock = null
        super.onDestroy()
    }
}
