import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_diagnostics.dart';

class ShutdownSteps {
  ShutdownSteps({this.onStage});
  final void Function(String)? onStage;
  final _pending = <Object, Future<void>>{};
  final _completed = <Object>{};

  void reset(Object key) {
    _completed.remove(key);
  }

  Future<void> run(
    Object key,
    String label,
    Future<void> Function() operation, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (_completed.contains(key)) return;
    onStage?.call(label);
    final pending = _pending.putIfAbsent(key, () {
      final clock = Stopwatch()..start();
      AppDiagnostics.record('shutdown_step_start', stage: label);
      return Future<void>.sync(operation).then(
        (_) {
          _completed.add(key);
          _pending.remove(key);
          AppDiagnostics.record(
            'shutdown_step_complete',
            stage: label,
            durationMs: clock.elapsedMilliseconds,
          );
        },
        onError: (Object error, StackTrace stack) {
          _pending.remove(key);
          AppDiagnostics.record(
            'shutdown_step_failed',
            stage: label,
            durationMs: clock.elapsedMilliseconds,
            message: error,
          );
          Error.throwWithStackTrace(error, stack);
        },
      );
    });
    await pending.timeout(
      timeout,
      onTimeout: () {
        AppDiagnostics.record(
          'shutdown_step_waiting',
          stage: label,
          code: 'shutdown_timeout',
        );
        throw TimeoutException('$label 尚未完成；重試會繼續等待原工作，不會重複啟動。', timeout);
      },
    );
  }
}

Future<void> releaseExternalResource(
  String label,
  Future<void> Function() operation,
) async {
  try {
    await Future<void>.sync(operation).timeout(const Duration(seconds: 4));
  } catch (error) {
    AppDiagnostics.record(
      'shutdown_external_cleanup_failed',
      stage: label,
      message: error,
    );
  }
}

class CleanupFailures implements Exception {
  CleanupFailures(this.failures);
  final Map<String, Object> failures;
  @override
  String toString() =>
      failures.entries.map((entry) => '${entry.key}：${entry.value}').join('；');
}

class CleanupBatch {
  final failures = <String, Object>{};
  Future<bool> attempt(String label, Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (error) {
      failures[label] = error;
      AppDiagnostics.record('cleanup_failed', stage: label, message: error);
      return false;
    }
  }

  Future<void> run(Map<String, Future<void> Function()> actions) async {
    await Future.wait(
      actions.entries.map((entry) => attempt(entry.key, entry.value)),
    );
    check();
  }

  void check() {
    if (failures.isNotEmpty) throw CleanupFailures(Map.unmodifiable(failures));
  }
}

class ShutdownCoordinator {
  static final current = ShutdownCoordinator();
  final active = ValueNotifier(false);
  final stage = ValueNotifier('正在準備關閉');
  bool requested = false;
  final curtainSuppressed = ValueNotifier(false);
  final _participants = <Object, (int, String, Future<void> Function())>{};
  late final _steps = ShutdownSteps(onStage: (label) => stage.value = label);
  Future<void>? _closing;
  Future<void>? _settling;

  void register(
    Object owner,
    int phase,
    Future<void> Function() close, {
    String label = '正在釋放應用資源',
  }) {
    _participants[owner] = (phase, label, close);
    _steps.reset(owner);
  }

  void unregister(Object owner) {
    _participants.remove(owner);
  }

  Listenable get curtainState => Listenable.merge([active, curtainSuppressed]);
  static const Object _defaultCurtainOwner = _DefaultCurtainOwner();

  final _suppressedBy = <Object>{};
  void suppressCurtain(bool value, {Object owner = _defaultCurtainOwner}) {
    if (value) {
      _suppressedBy.add(owner);
    } else {
      _suppressedBy.remove(owner);
    }
    curtainSuppressed.value = _suppressedBy.isNotEmpty;
  }

  Future<void> close() =>
      _closing ??= _close().catchError((Object error, StackTrace stack) {
        _closing = null;
        active.value = false;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _close() async {
    requested = true;
    active.value = true;
    await settle();
  }

  Future<void> settle() => _settling ??= _settle().whenComplete(() {
    _settling = null;
  });

  Future<void> _settle() async {
    final entries = _participants.entries.toList()
      ..sort((a, b) => a.value.$1.compareTo(b.value.$1));
    final phases = entries.map((entry) => entry.value.$1).toSet();
    for (final phase in phases) {
      await CleanupBatch().run({
        for (final entry in entries.where((entry) => entry.value.$1 == phase))
          '${entry.value.$2} (${entries.indexOf(entry) + 1})': () => _steps.run(
            entry.key,
            entry.value.$2,
            entry.value.$3,
            timeout: const Duration(seconds: 90),
          ),
      });
    }
  }
}

class _DefaultCurtainOwner {
  const _DefaultCurtainOwner();
}
