import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_diagnostics.dart';
import 'app_failure.dart';

class BackgroundWorkSnapshot {
  const BackgroundWorkSnapshot({
    this.task = 'export',
    this.phase = 'unknown',
    this.failures = 0,
    this.retryAt,
    this.updatedAt,
    this.issue,
  });
  final String phase;
  final String task;
  String get taskLabel => BackgroundWorkMonitor.names[task] ?? '先前背景工作';
  final int failures;
  final DateTime? retryAt, updatedAt;
  final Map<String, dynamic>? issue;
  String get label => switch (phase) {
    'ready' => '最近檢查已完成',
    'waiting' => '等候背景工作重試',
    'blocked' => '背景工作需要手動處理',
    'pending' => '已要求重新檢查背景工作',
    'conditions' => '等待條件變更',
    'verify' => '操作結果待確認',
    _ => '尚無背景工作記錄',
  };
  Map<String, dynamic> toJson() => {
    'schema': 1,
    'task': task,
    'phase': phase,
    'failures': failures,
    'retryAt': retryAt?.toUtc().toIso8601String(),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'issue': issue,
  };
}

class BackgroundWorkMonitor {
  BackgroundWorkMonitor({this.task = 'export'})
    : _snapshot = BackgroundWorkSnapshot(task: task);
  static const names = <String, String>{
    'initialize': '初始化背景服務',
    'environment': '下載條件',
    'downloads': '下載監控',
    'export': '自動匯出',
    'mp4': '下載後解密與 MP4 封裝',
    'notification': '背景通知',
  };
  static final _tasks = <String, BackgroundWorkMonitor>{};
  static BackgroundWorkMonitor forTask(String task) {
    if (!names.containsKey(task)) throw ArgumentError.value(task);
    return _tasks.putIfAbsent(task, () => BackgroundWorkMonitor(task: task));
  }

  static BackgroundWorkMonitor get current => forTask('export');
  static Future<void> settleAll() async {
    await Future.wait(_tasks.values.map((monitor) => monitor.settled).toList());
    await Future.wait(_tasks.values.map((monitor) => monitor.flushed).toList());
  }

  final String task;
  static const _key = 'watcher.background.status';
  static final _preferences = SharedPreferencesAsync();
  Future<void>? _loaded, _running;
  Future<void> _writes = Future<void>.value();
  BackgroundWorkSnapshot _snapshot;
  String _stage = '初始化背景工作';
  bool _savedReady = false;
  BackgroundWorkSnapshot get snapshot => _snapshot;
  bool get running => _running != null;
  Future<void> get settled => _running ?? Future<void>.value();
  Future<void> get flushed => _writes;

  static Future<BackgroundWorkSnapshot> read() async {
    final snapshots = await readAll();
    final issues = snapshots
        .where((item) => {'waiting', 'blocked', 'verify'}.contains(item.phase))
        .toList();
    final candidates = issues.isNotEmpty ? issues : snapshots;
    candidates.sort(
      (a, b) => (b.updatedAt ?? DateTime(2000)).compareTo(
        a.updatedAt ?? DateTime(2000),
      ),
    );
    return candidates.first;
  }

  static Future<List<BackgroundWorkSnapshot>> readAll() async {
    final tasks = Platform.isAndroid ? names.keys : ['mp4', 'export'];
    final snapshots = await Future.wait(tasks.map((task) => _read(task)));
    if (snapshots.every((item) => item.phase == 'unknown')) {
      final previous = await _read('legacy');
      if (previous.issue != null) {
        snapshots.add(
          BackgroundWorkSnapshot(
            task: 'legacy',
            updatedAt: previous.updatedAt,
            issue: previous.issue,
          ),
        );
      }
    }
    return snapshots;
  }

  static Future<BackgroundWorkSnapshot> _read(String task) async {
    try {
      final raw = await _preferences.getString(
        task == 'legacy' ? _key : '$_key.$task',
      );
      if (raw == null) return BackgroundWorkSnapshot(task: task);
      if (raw.length > 16384) throw const FormatException();
      final data = jsonDecode(raw) as Map;
      if (data['schema'] != 1 ||
          !{
            'ready',
            'waiting',
            'blocked',
            'pending',
            'conditions',
            'verify',
          }.contains(data['phase']) ||
          data['failures'] is! int ||
          data['failures'] < 0 ||
          data['failures'] > 100) {
        throw const FormatException();
      }
      final rawIssue = data['issue'];
      Map<String, dynamic>? issue;
      if (rawIssue is Map) {
        issue = {
          for (final key in ['stage', 'code', 'message', 'time', 'disposition'])
            key: AppDiagnostics.sanitize(rawIssue[key]),
        };
      }
      return BackgroundWorkSnapshot(
        task: task,
        phase: data['phase'] as String,
        failures: data['failures'] as int,
        issue: issue,
        retryAt: DateTime.tryParse(data['retryAt']?.toString() ?? ''),
        updatedAt: DateTime.tryParse(data['updatedAt']?.toString() ?? ''),
      );
    } catch (_) {
      return BackgroundWorkSnapshot(
        task: task,
        issue: const {'message': '背景狀態記錄無法讀取'},
      );
    }
  }

  Future<void> _load() => _loaded ??= (() async {
    _snapshot = await _read(task);
  })();

  Future<T> step<T>(String stage, Future<T> Function() action) async {
    _stage = stage;
    return await action();
  }

  Future<void> _save() {
    final content = jsonEncode(_snapshot.toJson());
    return _writes = _writes.then((_) async {
      try {
        await _preferences.setString('$_key.$task', content);
      } catch (error) {
        AppDiagnostics.record(
          'background_status_save_failed',
          stage: _stage,
          message: error,
        );
      }
    });
  }

  Future<void> run(
    Future<void> Function() action, {
    bool Function()? cancelled,
  }) => _running ??= _run(action, cancelled).whenComplete(() {
    _running = null;
  });

  Future<void> _run(
    Future<void> Function() action,
    bool Function()? cancelled,
  ) async {
    await _load();
    if (cancelled?.call() ?? false) return;
    if ({'blocked', 'verify'}.contains(_snapshot.phase) ||
        (_snapshot.retryAt?.isAfter(DateTime.now()) ?? false)) {
      return;
    }
    _stage = '初始化背景工作';
    try {
      await action();
      if (cancelled?.call() ?? false) return;
      final recovered = {
        'waiting',
        'conditions',
        'verify',
        'blocked',
      }.contains(_snapshot.phase);
      _snapshot = BackgroundWorkSnapshot(
        task: task,
        phase: 'ready',
        updatedAt: DateTime.now(),
        issue: _snapshot.issue,
      );
      if (!_savedReady || recovered) {
        _savedReady = true;
        await _save();
        if (recovered) {
          AppDiagnostics.record('background_recovered', stage: _stage);
        }
      }
    } catch (error) {
      if (cancelled?.call() ?? false) {
        AppDiagnostics.record('background_cancelled', stage: _stage);
        return;
      }
      final code = error is AppFailure
          ? error.code
          : error is TimeoutException
          ? 'timeout'
          : error is SocketException
          ? 'network'
          : error is FileSystemException
          ? 'storage'
          : 'background_failure';
      final disposition = FailurePolicy.classify(error);
      if (disposition == FailureDisposition.cancelled) return;
      final waiting = disposition == FailureDisposition.conditions;
      final failures = waiting
          ? _snapshot.failures
          : (_snapshot.failures + 1).clamp(1, 100).toInt();
      final retry = disposition == FailureDisposition.retry && failures <= 3;
      final now = DateTime.now();
      _snapshot = BackgroundWorkSnapshot(
        task: task,
        phase: waiting
            ? 'conditions'
            : disposition == FailureDisposition.verify
            ? 'verify'
            : retry
            ? 'waiting'
            : 'blocked',
        failures: failures,
        updatedAt: now,
        retryAt: waiting
            ? now.add(const Duration(seconds: 5))
            : retry
            ? now.add(Duration(seconds: [5, 15, 45][failures - 1]))
            : null,
        issue: {
          'stage': _stage,
          'code': code,
          'disposition': disposition.name,
          'message': AppDiagnostics.sanitize(error),
          'time': now.toUtc().toIso8601String(),
        },
      );
      AppDiagnostics.record(
        'background_failed',
        stage: _stage,
        code: code,
        message: error,
      );
      await _save();
    }
  }

  Future<void> retry({bool verified = false}) async {
    await settled;
    await _load();
    if (_snapshot.phase == 'verify' && !verified) {
      throw AppFailure('請先核對操作結果，再要求重新檢查', code: 'verification_required');
    }
    _savedReady = false;
    _snapshot = BackgroundWorkSnapshot(
      task: task,
      phase: 'pending',
      updatedAt: DateTime.now(),
      issue: _snapshot.issue,
    );
    await _save();
  }
}
