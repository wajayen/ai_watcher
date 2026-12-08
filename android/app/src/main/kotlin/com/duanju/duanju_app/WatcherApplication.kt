package com.duanju.duanju_app

import android.app.Application
import com.pravera.flutter_foreground_task.FlutterForegroundTaskLifecycleListener
import com.pravera.flutter_foreground_task.FlutterForegroundTaskPlugin
import com.pravera.flutter_foreground_task.FlutterForegroundTaskStarter
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.ArrayDeque

class WatcherApplication : Application(), FlutterForegroundTaskLifecycleListener {
    private val channels = ArrayDeque<MethodChannel>()
    override fun onCreate() {
        super.onCreate()
        FlutterForegroundTaskPlugin.addTaskLifecycleListener(this)
    }
    override fun onEngineCreate(flutterEngine: FlutterEngine?) {
        if (flutterEngine != null) channels.addLast(DownloadEnvironmentChannel.attach(this, flutterEngine))
    }
    override fun onTaskStart(starter: FlutterForegroundTaskStarter) {}
    override fun onTaskRepeatEvent() {}
    override fun onTaskDestroy() {}
    override fun onEngineWillDestroy() { channels.pollFirst()?.setMethodCallHandler(null) }
}
