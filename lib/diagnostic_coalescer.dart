class _DiagnosticWindow {
  _DiagnosticWindow(this.emitted);
  Duration emitted;
  int suppressed = 0;
}

class DiagnosticCoalescer {
  DiagnosticCoalescer({
    Duration Function()? elapsed,
    this.interval = const Duration(minutes: 1),
    this.capacity = 64,
  }) : _elapsed = elapsed ?? (Stopwatch()..start()).readElapsed {
    if (capacity < 1 || interval <= Duration.zero) {
      throw ArgumentError('診斷合併設定無效');
    }
  }
  final Duration Function() _elapsed;
  final Duration interval;
  final int capacity;
  final _windows = <String, _DiagnosticWindow>{};
  int? admit(String key) {
    final now = _elapsed();
    var state = _windows.remove(key);
    if (state == null) {
      if (_windows.length >= capacity) _windows.remove(_windows.keys.first);
      _windows[key] = _DiagnosticWindow(now);
      return 0;
    }
    _windows[key] = state;
    if (now - state.emitted < interval) {
      state.suppressed++;
      return null;
    }
    final count = state.suppressed;
    state.suppressed = 0;
    state.emitted = now;
    return count;
  }

  int forget(String key) => _windows.remove(key)?.suppressed ?? 0;
}

extension on Stopwatch {
  Duration readElapsed() => elapsed;
}
