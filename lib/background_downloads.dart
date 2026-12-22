import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'package:shared_preferences/shared_preferences.dart';

import 'core_bridge.dart';
import 'local_store.dart';
import 'media_library.dart';
import 'app_build.dart';
import 'background_task_lifecycle.dart';
import 'background_work_monitor.dart';
import 'app_diagnostics.dart';
import 'app_shutdown.dart';

@pragma('vm:entry-point')
void downloadServiceEntry() {
  FlutterForegroundTask.setTaskHandler(DownloadTaskHandler());
}

class BackgroundDownloads {
  static Future<void> retryWork({String? task, bool verified = false}) async {
    if (task != null && !BackgroundWorkMonitor.names.containsKey(task)) return;
    if (androidActive) {
      await ensureStarted();
      FlutterForegroundTask.sendDataToTask({
        'action': 'retryBackground',
        'task': task,
        'verified': verified,
      });
    } else {
      await Future.wait(
        (task == null ? ['mp4', 'export'] : [task]).map(
          (id) => BackgroundWorkMonitor.forTask(id).retry(verified: verified),
        ),
      );
      MediaLibrary.current?.retryAutomatic();
    }
  }

  static Future<void> withRecoveryPause(
    Future<void> Function() install, {
    Future<bool> Function()? pauseService,
    Future<void> Function()? restartService,
  }) async {
    final paused = await (pauseService ?? _stopForRecovery)();
    try {
      await install();
    } catch (error, stack) {
      if (paused) {
        try {
          await (restartService ?? ensureStarted)();
        } catch (restartError) {
          AppDiagnostics.record(
            'recovery_background_restart_failed',
            message: restartError,
          );
          throw AppFailure('設定還原失敗，背景下載服務也無法重新啟動：$error', cause: error);
        }
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  static Future<bool> _stopForRecovery() async {
    if (!androidActive || !await _isServiceRunning()) {
      return false;
    }
    final result = await FlutterForegroundTask.stopService();
    if (result is ServiceRequestFailure) throw AppFailure('請先停止背景工作再還原資料');
    final timer = Stopwatch()..start();
    while (await _isServiceRunning()) {
      if (timer.elapsed >= const Duration(seconds: 10)) {
        throw AppFailure('背景工作尚未停止，請稍後再還原');
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return true;
  }

  static bool get androidActive =>
      Platform.isAndroid || defaultTargetPlatform == TargetPlatform.android;

  static bool castDeliveryActive(String? device) =>
      device != null && device.isNotEmpty;

  static Future<bool> _foregroundChannelAvailable() async {
    try {
      await const MethodChannel(
        'flutter_foreground_task/methods',
      ).invokeMethod('isRunningService');
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _isServiceRunning() async {
    try {
      return await FlutterForegroundTask.isRunningService;
    } catch (_) {
      return false;
    }
  }

  static const _castDeliveryKey = 'watcher.cast.delivery';
  static SharedPreferencesAsync? _cachedCastPreferences;

  static SharedPreferencesAsync get _castPreferences =>
      _cachedCastPreferences ??= SharedPreferencesAsync();
  static Future<void>? _preparation;
  static Future<void> _castChanges = Future<void>.value();

  static Future<void> prepare() async {
    if (!androidActive) return;
    await (_preparation ??= _prepareAndroid().catchError((Object error) {
      _preparation = null;
      throw error;
    }));
  }

  static Future<void> _prepareAndroid() async {
    try {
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
          allowAutoRestart: true,
          autoRunOnBoot: false,
          autoRunOnMyPackageReplaced: false,
          stopWithTask: false,
        ),
      );
    } catch (_) {}
    SharedPreferencesAsync? asyncPrefs;
    try {
      asyncPrefs = _castPreferences;
    } catch (_) {}
    SharedPreferences? preferences;
    try {
      preferences = await SharedPreferences.getInstance();
    } catch (_) {}
    final delivery = asyncPrefs == null
        ? null
        : await asyncPrefs.getString(_castDeliveryKey);
    final hadCast =
        castDeliveryActive(delivery) ||
        preferences?.getBool('watcher.cast.active') == true;
    if (asyncPrefs != null && !castDeliveryActive(delivery)) {
      await asyncPrefs.remove(_castDeliveryKey);
    }
    if (preferences != null) {
      await preferences.remove('watcher.cast.active');
      await preferences.remove('watcher.cast.device');
    }
    if (hadCast && await _isServiceRunning()) {
      await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: '正在檢查背景工作',
      );
    }
  }

  static Future<void> ensureStarted() async {
    if (!androidActive) return;
    await prepare();
    if (await _isServiceRunning()) return;
    try {
      await FlutterForegroundTask.requestNotificationPermission();
    } catch (_) {}
    Object? startError;
    StackTrace? startStack;
    Object? failure;
    try {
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
      failure = result;
    } catch (error, stack) {
      startError = error;
      startStack = stack;
    }
    if (startError != null) {
      Error.throwWithStackTrace(startError, startStack ?? StackTrace.current);
    }
    if (failure is ServiceRequestFailure) {
      if (!await _foregroundChannelAvailable()) return;
      throw AppFailure('背景下載服務啟動失敗，請讓應用保持在前景後重試。');
    }
  }

  static Future<void> setCastActive(bool active, {String deviceName = ''}) =>
      _queueCastChange(() => _updateCast(active, deviceName.trim()));

  static Future<void> hideCastNotification() => _queueCastChange(() async {
    SharedPreferencesAsync? asyncPrefs;
    try {
      asyncPrefs = _castPreferences;
    } catch (_) {}
    if (asyncPrefs == null) return;
    if (await asyncPrefs.getString(_castDeliveryKey) == null) return;
    await asyncPrefs.setString(_castDeliveryKey, '');
    if (await _isServiceRunning()) {
      await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: '正在處理背景工作',
      );
    }
  });

  static Future<void> _queueCastChange(Future<void> Function() operation) {
    if (!androidActive) return Future<void>.value();
    final next = _castChanges.catchError((Object _) {}).then((_) async {
      await prepare();
      await operation();
    });
    _castChanges = next;
    return next;
  }

  static String? _castNotification(String? deviceName) =>
      deviceName == null || deviceName.isEmpty
      ? null
      : '正在投放至 $deviceName，保持背景連線';

  static Future<void> _updateCast(bool active, String deviceName) async {
    SharedPreferencesAsync? asyncPrefs;
    try {
      asyncPrefs = _castPreferences;
    } catch (_) {}
    if (!active) {
      if (asyncPrefs != null) await asyncPrefs.remove(_castDeliveryKey);
      if (await _isServiceRunning()) {
        await FlutterForegroundTask.updateService(
          notificationTitle: appName,
          notificationText: '投放已結束，正在檢查背景工作',
        );
      }
      return;
    }
    final text = _castNotification(deviceName) ?? '正在處理背景工作';
    if (asyncPrefs != null) {
      await asyncPrefs.setString(_castDeliveryKey, deviceName);
    }
    if (await _isServiceRunning()) {
      final result = await FlutterForegroundTask.updateService(
        notificationTitle: appName,
        notificationText: text,
      );
      if (result is ServiceRequestFailure) {
        if (asyncPrefs != null) await asyncPrefs.remove(_castDeliveryKey);
        throw AppFailure('無法更新投放背景服務：${result.error}');
      }
      return;
    }
    try {
      await FlutterForegroundTask.requestNotificationPermission();
    } catch (_) {}
    Object? startError;
    StackTrace? startStack;
    Object? failure;
    try {
      final result = await FlutterForegroundTask.startService(
        serviceId: 2407,
        serviceTypes: [ForegroundServiceTypes.mediaPlayback],
        notificationTitle: appName,
        notificationText: text,
        callback: downloadServiceEntry,
      );
      failure = result;
    } catch (error, stack) {
      startError = error;
      startStack = stack;
    }
    if (startError != null) {
      Error.throwWithStackTrace(startError, startStack ?? StackTrace.current);
    }
    if (failure is ServiceRequestFailure) {
      if (!await _foregroundChannelAvailable()) return;
      if (asyncPrefs != null) await asyncPrefs.remove(_castDeliveryKey);
      throw AppFailure('投放背景服務啟動失敗：${(failure.error)}');
    }
  }
}

class DownloadTaskHandler extends TaskHandler {
  final _monitor = BackgroundWorkMonitor.forTask('initialize');
  final _environment = BackgroundWorkMonitor.forTask('environment');
  final _downloads = BackgroundWorkMonitor.forTask('downloads');
  final _export = BackgroundWorkMonitor.forTask('export');
  final _mp4 = BackgroundWorkMonitor.forTask('mp4');
  final _notification = BackgroundWorkMonitor.forTask('notification');
  String _lastStatus = '正在準備背景工作';
  final repository = NativeRepository(background: true);
  MediaLibrary? library;
  LocalStore? _store;
  late final _lifecycle = BackgroundTaskLifecycle(
    initialize: _initialize,
    process: _performUpdate,
    release: _release,
  );
  int _idle = 0;
  bool _idleStopRequested = false;
  bool get _stopping => _lifecycle.stopping || _idleStopRequested;
  Future<void>? _cycling;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) => _cycle();

  Future<void> _cycle() => _cycling ??= _performCycle().whenComplete(() {
    _cycling = null;
  });

  Future<void> _performCycle() async {
    if (_lifecycle.stopping) return;
    if (!_lifecycle.ready) {
      await _monitor.run(_lifecycle.start, cancelled: () => _stopping);
    } else {
      await _lifecycle.update();
    }
    if (!_stopping) unawaited(_updateNotification());
  }

  Future<void> _updateNotification() async {
    final failures = BackgroundWorkMonitor.names.keys
        .map(BackgroundWorkMonitor.forTask)
        .where(
          (monitor) =>
              {'waiting', 'blocked', 'verify'}.contains(monitor.snapshot.phase),
        )
        .toList();
    final text = failures.isEmpty
        ? _lastStatus
        : '${failures.first.snapshot.taskLabel}：${failures.first.snapshot.label}';
    await _notification.run(
      () => _notification.step('更新背景通知', () => _notify(text)),
      cancelled: () => _stopping,
    );
  }

  Future<void> _notify(String text) async {
    final result = await FlutterForegroundTask.updateService(
      notificationTitle: appName,
      notificationText: text,
    );
    if (result is ServiceRequestFailure) {
      throw AppFailure('背景通知無法更新', code: 'notification', cause: result.error);
    }
  }

  Future<void> _initialize() async {
    await _monitor.step('初始化原生核心', repository.initialize);
    if (_lifecycle.stopping) return;
    final store = LocalStore(
      await _monitor.step('讀取背景設定', SharedPreferences.getInstance),
    );
    _store = store;
    try {
      await _monitor.step('讀取本機資料庫', () => store.ready);
    } catch (_) {
      store.dispose();
      await store.closed;
      _store = null;
      rethrow;
    }
    if (_lifecycle.stopping) return;
    library = MediaLibrary(repository, store, automaticWorker: true);
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    unawaited(_cycle());
  }

  Future<void> _performUpdate() async {
    if (_stopping) return;
    unawaited(
      _environment.run(
        () => _environment.step(
          '檢查下載條件',
          () => repository.refreshDownloadEnvironment(strict: true),
        ),
        cancelled: () => _stopping,
      ),
    );
    unawaited(
      _downloads.run(() async {
        final jobs = await _downloads.step('讀取下載工作', repository.downloads);
        if (_stopping) return;
        final active = jobs.where((job) => job.active).toList();
        final work = await _downloads.step(
          '檢查背景工作',
          () => repository.workLease('', ''),
        );
        if (_stopping) return;
        final castDevice = await _downloads.step(
          '讀取投放狀態',
          () => BackgroundDownloads._castPreferences.getString(
            BackgroundDownloads._castDeliveryKey,
          ),
        );
        if (_stopping) return;
        final bytes = active.fold<int>(0, (total, job) => total + job.bytes);
        _lastStatus =
            BackgroundDownloads._castNotification(castDevice) ??
            (work > 0
                ? '正在更新站源或處理本機媒體'
                : active.isNotEmpty
                ? active.every((job) => job.state == 'waiting')
                      ? '${active.length} 集${active.first.stateLabel}'
                      : '${active.length} 集下載或後製中 · ${(bytes / 1048576).toStringAsFixed(1)} MB'
                : '下載已完成或暫停');
        _idle = active.isEmpty && work == 0 && castDevice == null
            ? _idle + 1
            : 0;
        final fault = BackgroundWorkMonitor.names.keys
            .map(BackgroundWorkMonitor.forTask)
            .any(
              (monitor) => {
                'waiting',
                'blocked',
                'verify',
              }.contains(monitor.snapshot.phase),
            );
        if (_idle >= 5 &&
            !fault &&
            library?.busy != true &&
            !_export.running &&
            !_mp4.running &&
            library?.finalizeBusy != true) {
          _idleStopRequested = true;
          unawaited(FlutterForegroundTask.stopService());
        }
      }, cancelled: () => _stopping),
    );
    final worker = library;
    if (worker != null) {
      unawaited(_mp4.run(worker.finalizeDownloads, cancelled: () => _stopping));
      unawaited(
        _export.run(
          () => _export.step(
            '自動匯出媒體',
            () => worker.maybeExport(reportFailure: true),
          ),
          cancelled: () => _stopping,
        ),
      );
    }
  }

  @override
  void onNotificationButtonPressed(String id) {
    if (id == 'pause' && !_lifecycle.stopping) {
      unawaited(repository.controlDownloads('pauseAll'));
    }
  }

  @override
  void onNotificationPressed() {
    FlutterForegroundTask.launchApp();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _lifecycle.stop(isTimeout: isTimeout);
    await BackgroundWorkMonitor.settleAll();
  }

  @override
  void onReceiveData(Object data) {
    if (data is Map &&
        data['action'] == 'retryBackground' &&
        !_lifecycle.stopping) {
      final task = data['task'];
      if (task == null ||
          task is String && BackgroundWorkMonitor.names.containsKey(task)) {
        unawaited(
          _retryWork(task as String?, verified: data['verified'] == true),
        );
      }
    }
  }

  Future<void> _retryWork(String? task, {bool verified = false}) async {
    try {
      final tasks = task == null ? BackgroundWorkMonitor.names.keys : [task];
      await Future.wait(
        tasks.map(
          (id) => BackgroundWorkMonitor.forTask(id).retry(verified: verified),
        ),
      );
      if (_lifecycle.stopping) return;
      if (task == null || task == 'export') library?.retryAutomatic();
      await _cycle();
    } catch (error) {
      AppDiagnostics.record('background_retry_failed', message: error);
    }
  }

  final _releaseSteps = ShutdownSteps();
  Future<void> _release(bool isTimeout) async {
    final batch = CleanupBatch();
    if (isTimeout) {
      await Future.wait([
        batch.attempt(
          '暫停背景下載',
          () => _releaseSteps.run('pause', '暫停背景下載', () async {
            await repository.controlDownloads('pauseAll');
          }),
        ),
        batch.attempt(
          '取消媒體處理',
          () => _releaseSteps.run('ffmpeg', '取消媒體處理', () async {
            await FFmpegKit.cancel();
          }),
        ),
      ]);
    }
    final mediaClosed = await batch.attempt(
      '關閉媒體庫',
      () => _releaseSteps.run('library', '關閉媒體庫', () async {
        await library?.close();
        await _export.settled;
      }),
    );
    final monitorsClosed = await batch.attempt(
      '等待背景工作',
      () => _releaseSteps.run(
        'monitors',
        '等待背景工作',
        BackgroundWorkMonitor.settleAll,
      ),
    );
    if (mediaClosed && monitorsClosed) {
      await batch.attempt(
        '關閉背景資料庫',
        () => _releaseSteps.run('store', '關閉背景資料庫', () async {
          library?.dispose();
          library = null;
          final store = _store;
          store?.dispose();
          await store?.closed;
          _store = null;
        }),
      );
    }
    batch.check();
  }
}
