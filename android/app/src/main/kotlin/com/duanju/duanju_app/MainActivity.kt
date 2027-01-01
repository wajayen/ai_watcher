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
import android.view.KeyEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import androidx.mediarouter.media.MediaRouteSelector
import androidx.mediarouter.media.MediaRouter
import com.google.android.gms.cast.Cast
import com.google.android.gms.cast.CastDevice
import com.google.android.gms.cast.CastMediaControlIntent
import com.google.android.gms.cast.MediaInfo
import com.google.android.gms.cast.MediaLoadRequestData
import com.google.android.gms.cast.MediaMetadata
import com.google.android.gms.cast.MediaStatus
import com.google.android.gms.cast.MediaTrack
import com.google.android.gms.cast.framework.CastContext
import com.google.android.gms.cast.framework.CastSession
import com.google.android.gms.cast.framework.SessionManager
import com.google.android.gms.cast.framework.SessionManagerListener
import com.google.android.gms.cast.framework.media.RemoteMediaClient

class MainActivity : FlutterActivity() {
    private var storageAccess: StorageAccessChannel? = null

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: android.content.Intent?) {
        if (storageAccess?.activityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        storageAccess?.permissionsResult(requestCode)
    }

    private var castMulticastLock: android.net.wifi.WifiManager.MulticastLock? = null
    private var castWifiLock: android.net.wifi.WifiManager.WifiLock? = null
    private var castCpuLock: PowerManager.WakeLock? = null
    private var castContext: CastContext? = null
    private var castSessionManager: SessionManager? = null
    private var mediaRouter: MediaRouter? = null
    private var castRouteSelector: MediaRouteSelector? = null
    private var castEventSink: EventChannel.EventSink? = null
    private var pendingCastConnect: MethodChannel.Result? = null
    private var pendingCastHost: String? = null
    private var activeRemoteMediaClient: RemoteMediaClient? = null
    private var requestedCastContentId: String? = null
    private var castLoadGeneration = 0
    private var observedCastSession: CastSession? = null

    private val castListener = object : Cast.Listener() {
        override fun onVolumeChanged() {
            emitCastVolume()
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        val session = castSessionManager?.currentCastSession
        if (session?.isConnected == true &&
            (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP || event.keyCode == KeyEvent.KEYCODE_VOLUME_DOWN)
        ) {
            if (event.action == KeyEvent.ACTION_DOWN) {
                val change = if (event.keyCode == KeyEvent.KEYCODE_VOLUME_UP) 0.05 else -0.05
                runCatching {
                    session.setVolume((session.volume + change).coerceIn(0.0, 1.0))
                }
            }
            return true
        }
        return super.dispatchKeyEvent(event)
    }

    private val remoteMediaCallback = object : RemoteMediaClient.Callback() {
        override fun onStatusUpdated() {
            emitMediaStatus()
        }

        override fun onMetadataUpdated() {
            emitMediaStatus()
        }
    }

    private val castSessionListener = object : SessionManagerListener<CastSession> {
        override fun onSessionStarting(session: CastSession) {
            emitCastEvent("connecting")
        }

        override fun onSessionStarted(session: CastSession, sessionId: String) {
            emitCastEvent("connected")
            bindRemoteMediaClient(session)
            completePendingCastConnect(session)
        }

        override fun onSessionStartFailed(session: CastSession, error: Int) {
            pendingCastConnect?.error("CAST_START_FAILED", "Cast 工作階段啟動失敗：$error", null)
            pendingCastConnect = null
            pendingCastHost = null
            emitCastEvent("disconnected", "Cast 工作階段啟動失敗：$error")
        }

        override fun onSessionSuspended(session: CastSession, reason: Int) {
            emitCastEvent("reconnecting", "Cast 網路工作階段暫停：$reason")
        }

        override fun onSessionResuming(session: CastSession, sessionId: String) {
            emitCastEvent("reconnecting")
        }

        override fun onSessionResumed(session: CastSession, wasSuspended: Boolean) {
            emitCastEvent("connected")
            bindRemoteMediaClient(session)
            completePendingCastConnect(session)
        }

        override fun onSessionResumeFailed(session: CastSession, error: Int) {
            if (observedCastSession === session) unbindRemoteMediaClient()
            emitCastEvent("disconnected", "Cast 工作階段恢復失敗：$error")
        }

        override fun onSessionEnding(session: CastSession) {
            if (observedCastSession === session) unbindRemoteMediaClient()
        }

        override fun onSessionEnded(session: CastSession, error: Int) {
            if (observedCastSession != null && observedCastSession !== session) return
            unbindRemoteMediaClient()
            pendingCastConnect?.error("CAST_SESSION_ENDED", "Cast 工作階段已結束：$error", null)
            pendingCastConnect = null
            pendingCastHost = null
            emitCastEvent("disconnected", "Cast 工作階段已結束：$error")
        }
    }

    private val castRouteCallback = object : MediaRouter.Callback() {
        override fun onRouteAdded(router: MediaRouter, route: MediaRouter.RouteInfo) {
            selectPendingCastRoute()
        }

        override fun onRouteChanged(router: MediaRouter, route: MediaRouter.RouteInfo) {
            selectPendingCastRoute()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        storageAccess = StorageAccessChannel(this, flutterEngine)
        DownloadEnvironmentChannel.attach(applicationContext, flutterEngine)
        initializeNativeCast(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/device")
            .setMethodCallHandler { call, result ->
                if (call.method == "lanBackground") {
                    if (call.argument<Boolean>("enabled") == true) {
                        LanConnectionService.start(applicationContext) { error ->
                            if (error == null) result.success(null)
                            else result.error("lan_background", error.message, null)
                        }
                    } else {
                        applicationContext.stopService(android.content.Intent(applicationContext, LanConnectionService::class.java))
                        result.success(null)
                    }
                } else if (call.method == "lanMode") {
                    try {
                        LanConnectionService.mode(call.argument<Boolean>("streaming") == true, call.argument<Boolean>("discovering") == true)
                        result.success(null)
                    } catch (error: Exception) {
                        result.error("lan_resource", error.message, null)
                    }
                } else if (call.method == "lanStatus") {
                    result.success(LanConnectionService.status())
                } else if (call.method == "screenBrightness") {
                    val percent = (call.argument<Number>("percent")?.toDouble() ?: 100.0).coerceIn(0.0, 100.0)
                    val attributes = window.attributes
                    attributes.screenBrightness = (percent / 100.0).toFloat()
                    window.attributes = attributes
                    result.success(null)
                } else if (call.method == "deviceInfo") {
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

    private fun initializeNativeCast(flutterEngine: FlutterEngine) {
        try {
            castContext = CastContext.getSharedInstance(applicationContext)
            castSessionManager = castContext?.sessionManager
            castSessionManager?.addSessionManagerListener(castSessionListener, CastSession::class.java)
            mediaRouter = MediaRouter.getInstance(applicationContext)
            castRouteSelector = MediaRouteSelector.Builder()
                .addControlCategory(CastMediaControlIntent.categoryForCast(CastMediaControlIntent.DEFAULT_MEDIA_RECEIVER_APPLICATION_ID))
                .build()
        } catch (error: Exception) {
            android.util.Log.e("WatcherCast", "Cast SDK initialization failed", error)
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/native_cast")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "connect" -> connectCast(call.argument<String>("host").orEmpty(), result)
                    "loadMedia" -> loadCastMedia(call.arguments as? Map<*, *>, result)
                    "play" -> withRemoteMediaClient(result) { it.play(); result.success(null) }
                    "pause" -> withRemoteMediaClient(result) { it.pause(); result.success(null) }
                    "stopMedia" -> withRemoteMediaClient(result) { it.stop(); result.success(null) }
                    "seek" -> withRemoteMediaClient(result) {
                        it.seek(call.argument<Number>("positionMs")?.toLong() ?: 0L)
                        result.success(null)
                    }
                    "setVolume" -> {
                        val volume = call.argument<Number>("volume")?.toDouble()
                        val session = castSessionManager?.currentCastSession
                        if (volume == null || session == null) {
                            result.error("NO_CAST_SESSION", "沒有可控制的 Cast 工作階段", null)
                        } else {
                            runCatching {
                                session.setVolume(volume.coerceIn(0.0, 1.0))
                                session.requestStatus()
                            }.onSuccess {
                                result.success(null)
                            }.onFailure { error ->
                                result.error(
                                    "CAST_VOLUME_FAILED",
                                    "電視端拒絕調整裝置音量：${error.message}",
                                    null,
                                )
                            }
                        }
                    }
                    "setSubtitle" -> withRemoteMediaClient(result) {
                        val trackId = call.argument<Number>("trackId")?.toLong()
                        it.setActiveMediaTracks(if (trackId == null) longArrayOf() else longArrayOf(trackId))
                        result.success(null)
                    }
                    "disconnect" -> {
                        castSessionManager?.endCurrentSession(true)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "duanju/native_cast_events")
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    castEventSink = events
                    emitCastEvent(if (castSessionManager?.currentCastSession?.isConnected == true) "connected" else "disconnected")
                    emitMediaStatus()
                }

                override fun onCancel(arguments: Any?) {
                    castEventSink = null
                }
            })
    }

    private fun connectCast(host: String, result: MethodChannel.Result) {
        if (host.isBlank()) {
            result.error("INVALID_HOST", "Cast 裝置位址無效", null)
            return
        }
        val manager = castSessionManager
        if (manager == null || mediaRouter == null) {
            result.error("CAST_SDK_UNAVAILABLE", "Google Cast SDK 尚未初始化", null)
            return
        }
        val current = manager.currentCastSession
        if (current?.isConnected == true && current.castDevice?.ipAddress?.hostAddress == host) {
            bindRemoteMediaClient(current)
            result.success(null)
            return
        }
        if (pendingCastConnect != null) {
            result.error("CAST_CONNECTING", "Cast 連線正在進行", null)
            return
        }
        pendingCastHost = host
        pendingCastConnect = result
        selectPendingCastRoute()
        android.os.Handler(mainLooper).postDelayed({
            if (pendingCastConnect === result) {
                pendingCastConnect = null
                pendingCastHost = null
                result.error("CAST_ROUTE_NOT_FOUND", "Cast SDK 尚未找到所選電視裝置", null)
            }
        }, 12000L)
    }

    private fun selectPendingCastRoute() {
        val host = pendingCastHost ?: return
        val router = mediaRouter ?: return
        val route = router.routes.firstOrNull { candidate ->
            val device = candidate.extras?.let { CastDevice.getFromBundle(it) }
            device?.ipAddress?.hostAddress == host
        } ?: return
        route.select()
    }

    private fun completePendingCastConnect(session: CastSession) {
        val pending = pendingCastConnect ?: return
        val actualHost = session.castDevice?.ipAddress?.hostAddress
        if (pendingCastHost != null && pendingCastHost != actualHost) return
        pendingCastConnect = null
        pendingCastHost = null
        pending.success(null)
    }

    private fun loadCastMedia(arguments: Map<*, *>?, result: MethodChannel.Result) {
        val client = activeRemoteMediaClient
        val url = arguments?.get("url") as? String
        val contentType = arguments?.get("contentType") as? String
        if (client == null || url == null || contentType == null) {
            result.error("NO_CAST_SESSION", "Cast 工作階段或影片網址無效", null)
            return
        }
        val metadata = MediaMetadata(MediaMetadata.MEDIA_TYPE_MOVIE)
        (arguments["title"] as? String)?.let { metadata.putString(MediaMetadata.KEY_TITLE, it) }
        val tracks = (arguments["tracks"] as? List<*>)?.mapNotNull { item ->
            val track = item as? Map<*, *> ?: return@mapNotNull null
            val id = (track["id"] as? Number)?.toLong() ?: return@mapNotNull null
            val trackUrl = track["url"] as? String ?: return@mapNotNull null
            MediaTrack.Builder(id, MediaTrack.TYPE_TEXT)
                .setSubtype(MediaTrack.SUBTYPE_SUBTITLES)
                .setName(track["label"] as? String ?: "字幕")
                .setLanguage(track["language"] as? String ?: "und")
                .setContentId(trackUrl)
                .setContentType("text/vtt")
                .build()
        } ?: emptyList()
        val isLiveStream = arguments["isLive"] as? Boolean ?: false
        val mediaInfo = MediaInfo.Builder(url)
            .setContentType(contentType)
            .setStreamType(if (isLiveStream) MediaInfo.STREAM_TYPE_LIVE else MediaInfo.STREAM_TYPE_BUFFERED)
            .setMetadata(metadata)
            .setMediaTracks(tracks)
            .apply {
                (arguments["durationMs"] as? Number)?.toLong()?.takeIf { it > 0 }?.let {
                    setStreamDuration(it)
                }
            }
            .build()
        val request = MediaLoadRequestData.Builder()
            .setMediaInfo(mediaInfo)
            .setAutoplay(true)
            .apply {
                (arguments["startPositionMs"] as? Number)?.toLong()?.let { setCurrentTime(it) }
                (arguments["activeTrackId"] as? Number)?.toLong()?.let { setActiveTrackIds(longArrayOf(it)) }
            }
            .build()
        requestedCastContentId = url
        val generation = ++castLoadGeneration
        client.load(request).setResultCallback { loadResult ->
            if (activeRemoteMediaClient !== client || generation != castLoadGeneration) {
                result.error("CAST_LOAD_SUPERSEDED", "投放影片已切換或工作階段已結束", null)
            } else if (loadResult.status.isSuccess) {
                (arguments["playbackRate"] as? Number)?.toFloat()?.takeIf { it > 0f }?.let {
                    client.setPlaybackRate(it.toDouble())
                }
                client.requestStatus()
                emitMediaStatus()
                result.success(null)
            } else {
                requestedCastContentId = null
                result.error("CAST_LOAD_FAILED", "電視拒絕載入影片：${loadResult.status.statusMessage}", null)
            }
        }
    }

    private fun withRemoteMediaClient(result: MethodChannel.Result, action: (RemoteMediaClient) -> Unit) {
        val client = activeRemoteMediaClient
        if (client == null) {
            result.error("NO_CAST_SESSION", "沒有可控制的 Cast 工作階段", null)
        } else {
            action(client)
        }
    }

    private fun bindRemoteMediaClient(session: CastSession) {
        val next = session.remoteMediaClient ?: return
        if (activeRemoteMediaClient !== next) {
            unbindRemoteMediaClient()
            activeRemoteMediaClient = next
            next.registerCallback(remoteMediaCallback)
        }
        if (observedCastSession !== session) {
            observedCastSession?.removeCastListener(castListener)
            observedCastSession = session
            session.addCastListener(castListener)
        }
        emitCastVolume()
        next.requestStatus()
        emitMediaStatus()
    }

    private fun unbindRemoteMediaClient() {
        castLoadGeneration++
        requestedCastContentId = null
        activeRemoteMediaClient?.unregisterCallback(remoteMediaCallback)
        activeRemoteMediaClient = null
        observedCastSession?.removeCastListener(castListener)
        observedCastSession = null
    }

    private fun emitCastVolume() {
        val session = observedCastSession ?: return
        runCatching {
            castEventSink?.success(mapOf("volume" to session.volume))
        }
    }

    private fun emitMediaStatus(progressMs: Long? = null, durationMs: Long? = null) {
        if (observedCastSession?.isConnected != true) return
        val client = activeRemoteMediaClient ?: return
        val status = client.mediaStatus
        val expectedContentId = requestedCastContentId
        if (expectedContentId != null) {
            if (status?.mediaInfo?.contentId != expectedContentId) return
            requestedCastContentId = null
        }
        val playerState = when (status?.playerState) {
            MediaStatus.PLAYER_STATE_PLAYING -> "playing"
            MediaStatus.PLAYER_STATE_PAUSED -> "paused"
            MediaStatus.PLAYER_STATE_BUFFERING -> "buffering"
            MediaStatus.PLAYER_STATE_IDLE -> "idle"
            else -> "connected"
        }
        val idleReason = when (status?.idleReason) {
            MediaStatus.IDLE_REASON_NONE -> "NONE"
            MediaStatus.IDLE_REASON_FINISHED -> "FINISHED"
            MediaStatus.IDLE_REASON_CANCELED -> "CANCELED"
            MediaStatus.IDLE_REASON_INTERRUPTED -> "INTERRUPTED"
            MediaStatus.IDLE_REASON_ERROR -> "ERROR"
            else -> null
        }
        emitCastEvent(playerState, idleReason, mapOf(
            "positionMs" to (progressMs?.takeIf { it >= 0 } ?: client.approximateStreamPosition),
            "durationMs" to (durationMs?.takeIf { it > 0 } ?: client.streamDuration),
            "volume" to castSessionManager?.currentCastSession?.volume,
            "playerStateCode" to status?.playerState,
            "idleReasonCode" to status?.idleReason,
            "contentType" to status?.mediaInfo?.contentType,
        ))
    }

    private fun emitCastEvent(state: String, detail: String? = null, values: Map<String, Any?> = emptyMap()) {
        val event = mutableMapOf<String, Any?>("state" to state)
        if (detail != null) event["detail"] = detail
        event.putAll(values)
        runOnUiThread { castEventSink?.success(event) }
    }

    override fun onStart() {
        super.onStart()
        val selector = castRouteSelector ?: return
        mediaRouter?.addCallback(selector, castRouteCallback, MediaRouter.CALLBACK_FLAG_REQUEST_DISCOVERY)
    }

    override fun onStop() {
        mediaRouter?.removeCallback(castRouteCallback)
        super.onStop()
    }

    override fun onDestroy() {
        storageAccess?.close()
        storageAccess = null
        castSessionManager?.removeSessionManagerListener(castSessionListener, CastSession::class.java)
        mediaRouter?.removeCallback(castRouteCallback)
        unbindRemoteMediaClient()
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
