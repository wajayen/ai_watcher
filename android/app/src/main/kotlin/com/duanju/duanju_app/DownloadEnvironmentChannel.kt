package com.duanju.duanju_app

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.BatteryManager
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

object DownloadEnvironmentChannel {
    fun attach(context: Context, engine: FlutterEngine): MethodChannel {
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "watcher/download_environment")
        channel.setMethodCallHandler { call, result ->
            if (call.method != "snapshot") { result.notImplemented() } else {
                try {
                    val connectivity = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
                    val network = connectivity?.activeNetwork
                    val capabilities = if (network == null) null else connectivity?.getNetworkCapabilities(network)
                    val battery = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
                    val status = battery?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
                    result.success(mapOf(
                        "networkKnown" to (connectivity != null),
                        "connected" to (capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true),
                        "metered" to (connectivity?.isActiveNetworkMetered ?: true),
                        "chargingKnown" to (battery != null),
                        "charging" to (status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL)
                    ))
                } catch (error: Exception) {
                    result.success(mapOf("networkKnown" to false, "chargingKnown" to false))
                }
            }
        }
        return channel
    }
}
