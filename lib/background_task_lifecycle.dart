import 'dart:async';

class BackgroundTaskLifecycle {
  BackgroundTaskLifecycle({
    required this.initialize,
    required this.process,
    required this.release,
  });

  final Future<void> Function() initialize;
  final Future<void> Function() process;
  final Future<void> Function(bool isTimeout) release;
  Future<void>? _starting;
  Future<void>? _updating;
  Future<void>? _stopping;
  bool _stopRequested = false;
  bool _ready = false;

  bool get stopping => _stopRequested;
  bool get ready => _ready;

  Future<void> start() {
    if (_stopRequested) return _stopping ?? Future<void>.value();
    return _starting ??= _start().catchError((Object error, StackTrace stack) {
      _starting = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _start() async {
    await initialize();
    _ready = true;
    if (!_stopRequested) await update();
  }

  Future<void> update() {
    if (_stopRequested || !_ready) return Future<void>.value();
    return _updating ??= Future<void>.sync(
      process,
    ).whenComplete(() => _updating = null);
  }

  Future<void> stop({bool isTimeout = false}) {
    _stopRequested = true;
    return _stopping ??= _stop(isTimeout).catchError((
      Object error,
      StackTrace stack,
    ) {
      _stopping = null;
      Error.throwWithStackTrace(error, stack);
    });
  }

  Future<void> _stop(bool isTimeout) async {
    try {
      await _starting;
    } catch (_) {}
    try {
      await _updating;
    } catch (_) {}
    await release(isTimeout);
    _ready = false;
  }
}
