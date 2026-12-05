import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'core_bridge.dart';
import 'local_store.dart';
import 'media_library.dart';
import 'app_build.dart';

@pragma('vm:entry-point')
void downloadServiceEntry() {
  FlutterForegroundTask.setTaskHandler(DownloadTaskHandler());
}

class BackgroundDownloads {
  static const _castActiveKey = 'watcher.cast.active';
  static const _castDeviceKey = 'watcher.cast.device';

  static Future<void> prepare() async {
    if (!Platform.isAndroid) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'zhenguojian_downloads',
        channelName: '$appName下載',
        channelDescription: '背景下載與媒體處理進度',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(2000),
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: false,
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        stopWithTask: false,
      ),
    );
  }

  static Future<void> ensureStarted() async {
    if (!Platform.isAndroid) return;
    await prepare();
    if (await FlutterForegroundTask.isRunningService) return;
    await FlutterForegroundTask.requestNotificationPermission();
    final result = await FlutterForegroundTask.startService(
      serviceId: 2406,
      serviceTypes: [ForegroundServiceTypes.dataSync],
      notificationTitle: appName,
      notificationText: '正在準備背景工作',
      notificationButtons: [
        const NotificationButton(id: 'pause', text: '暫停下載'),
      ],
      callback: downloadServiceEntry,
    );
    if (result is ServiceRequestFailure) {
      throw AppFailure('背景下載服務啟動失敗，請讓應用保持在前景後重試。');
    }
  }

  static Future<void> setCastActive(
    bool active, {
    String deviceName = '',
  }) async {
    if (!Platform.isAndroid) return;
    await prepare();
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool(_castActiveKey, active);
    await preferences.setString(_castDeviceKey, active ? deviceName : '');
    if (!active) {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.updateService(
          notificationTitle: appName,
          notificationText: '投放已結束，正在檢查背景工作',
        );
      }
      return;
    }
    if (await FlutterForegroundTask.isRunningService) {
      final result = await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: '正在投放至 $deviceName，保持背景連線',
      );
      if (result is ServiceRequestFailure) {
        await preferences.setBool(_castActiveKey, false);
        await preferences.setString(_castDeviceKey, '');
        throw AppFailure('無法更新投放背景服務：${result.error}');
      }
      return;
    }
    await FlutterForegroundTask.requestNotificationPermission();
    final result = await FlutterForegroundTask.startService(
      serviceId: 2407,
      serviceTypes: [ForegroundServiceTypes.mediaPlayback],
      notificationTitle: appName,
      notificationText: '正在投放至 $deviceName，保持背景連線',
      callback: downloadServiceEntry,
    );
    if (result is ServiceRequestFailure) {
      await preferences.setBool(_castActiveKey, false);
      await preferences.setString(_castDeviceKey, '');
      throw AppFailure('投放背景服務啟動失敗：${result.error}');
    }
  }
}

class DownloadTaskHandler extends TaskHandler {
  final repository = NativeRepository(background: true);
  MediaLibrary? library;
  bool _polling = false;
  int _idle = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    await repository.initialize();
    final store = LocalStore(await SharedPreferences.getInstance());
    await store.ready;
    library = MediaLibrary(repository, store, automaticWorker: true);
    await _update();
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    unawaited(_update());
  }

  Future<void> _update() async {
    if (_polling) return;
    _polling = true;
    try {
      if (library != null) unawaited(library!.maybeExport());
      final jobs = await repository.downloads();
      final active = jobs.where((job) => job.active).toList();
      final work = await repository.workLease('', '');
      final preferences = await SharedPreferences.getInstance();
      final casting = preferences.getBool(BackgroundDownloads._castActiveKey) ?? false;
      if (active.isEmpty && work == 0 && !casting) {
        _idle++;
        if (_idle >= 5) {
          await FlutterForegroundTask.stopService();
          return;
        }
      } else {
        _idle = 0;
      }
      final bytes = active.fold<int>(0, (total, job) => total + job.bytes);
      final deviceName = preferences.getString(BackgroundDownloads._castDeviceKey) ?? '';
      await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: casting
            ? '正在投放至 $deviceName，保持背景連線'
            : work > 0
            ? '正在更新站源或處理本機媒體'
            : active.isEmpty
            ? '下載已完成或暫停'
            : '${active.length} 集下載中 · ${(bytes / 1048576).toStringAsFixed(1)} MB',
      );
    } catch (_) {
      await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: '正在等待下載工作',
      );
    } finally {
      _polling = false;
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'pause') unawaited(repository.controlDownloads('pauseAll'));
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await library?.cancel();
    library?.dispose();
    if (isTimeout) {
      await repository.controlDownloads('pauseAll');
      await FFmpegKit.cancel();
    }
  }
}
