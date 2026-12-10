import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import 'app_diagnostics.dart';
import 'app_failure.dart';

class BackgroundWorkSnapshot {
  const BackgroundWorkSnapshot({
    this.phase = 'unknown',
    this.failures = 0,
    this.retryAt,
    this.updatedAt,
    this.issue,
  });
  final String phase;
  final int failures;
  final DateTime? retryAt, updatedAt;
  final Map<String, dynamic>? issue;
  String get label => switch (phase) {
    'ready' => '最近檢查已完成',
    'waiting' => '等候背景工作重試',
    'blocked' => '背景工作需要手動處理',
    'pending' => '已要求重新檢查背景工作',
    _ => '尚無背景工作記錄',
  };
  Map<String, dynamic> toJson() => {
    'schema': 1,
    'phase': phase,
    'failures': failures,
    'retryAt': retryAt?.toUtc().toIso8601String(),
    'updatedAt': updatedAt?.toUtc().toIso8601String(),
    'issue': issue,
  };
}

class BackgroundWorkMonitor {
  static final current = BackgroundWorkMonitor();
  static const _key = 'watcher.background.status';
  static final _preferences = SharedPreferencesAsync();
  Future<void>? _loaded, _running;
  Future<void> _writes = Future<void>.value();
  BackgroundWorkSnapshot _snapshot = const BackgroundWorkSnapshot();
  String _stage = '初始化背景工作';
  bool _savedReady = false;
  BackgroundWorkSnapshot get snapshot => _snapshot;
  Future<void> get settled => _running ?? Future<void>.value();
  Future<void> get flushed => _writes;

  static Future<BackgroundWorkSnapshot> read() async {
    try {
      final raw = await _preferences.getString(_key);
      if (raw == null) return const BackgroundWorkSnapshot();
      if (raw.length > 16384) throw const FormatException();
      final data = jsonDecode(raw) as Map;
      if (data['schema'] != 1 ||
          !{'ready', 'waiting', 'blocked', 'pending'}.contains(data['phase']) ||
          data['failures'] is! int ||
          data['failures'] < 0 ||
          data['failures'] > 100) {
        throw const FormatException();
      }
      final rawIssue = data['issue'];
      Map<String, dynamic>? issue;
      if (rawIssue is Map) {
        issue = {
          for (final key in ['stage', 'code', 'message', 'time'])
            key: AppDiagnostics.sanitize(rawIssue[key]),
        };
      }
      return BackgroundWorkSnapshot(
        phase: data['phase'] as String,
        failures: data['failures'] as int,
        issue: issue,
        retryAt: DateTime.tryParse(data['retryAt']?.toString() ?? ''),
        updatedAt: DateTime.tryParse(data['updatedAt']?.toString() ?? ''),
      );
    } catch (_) {
      return const BackgroundWorkSnapshot(issue: {'message': '背景狀態記錄無法讀取'});
    }
  }

  Future<void> _load() => _loaded ??= (() async {
    _snapshot = await read();
  })();

  Future<T> step<T>(String stage, Future<T> Function() action) async {
    _stage = stage;
    return await action();
  }

  Future<void> _save() {
    final content = jsonEncode(_snapshot.toJson());
    return _writes = _writes.then((_) async {
      try {
        await _preferences.setString(_key, content);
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
    if (_snapshot.phase == 'blocked' ||
        (_snapshot.retryAt?.isAfter(DateTime.now()) ?? false))
      return;
    _stage = '初始化背景工作';
    try {
      await action();
      if (cancelled?.call() ?? false) return;
      final recovered = _snapshot.failures > 0;
      _snapshot = BackgroundWorkSnapshot(
        phase: 'ready',
        updatedAt: DateTime.now(),
        issue: _snapshot.issue,
      );
      if (!_savedReady || recovered) {
        _savedReady = true;
        await _save();
        if (recovered)
          AppDiagnostics.record('background_recovered', stage: _stage);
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
      final retryable =
          error is TimeoutException ||
          error is SocketException ||
          {
            'network',
            'timeout',
            'native_worker',
            'native_overload',
            'notification',
            'request_timeout',
          }.contains(code);
      final failures = (_snapshot.failures + 1).clamp(1, 100).toInt();
      final retry = retryable && failures <= 3;
      final now = DateTime.now();
      _snapshot = BackgroundWorkSnapshot(
        phase: retry ? 'waiting' : 'blocked',
        failures: failures,
        updatedAt: now,
        retryAt: retry
            ? now.add(Duration(seconds: [5, 15, 45][failures - 1]))
            : null,
        issue: {
          'stage': _stage,
          'code': code,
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

  Future<void> retry() async {
    await settled;
    await _load();
    _savedReady = false;
    _snapshot = BackgroundWorkSnapshot(
      phase: 'pending',
      updatedAt: DateTime.now(),
      issue: _snapshot.issue,
    );
    await _save();
  }
}
