class LanConnectionHealth {
  LanConnectionHealth({Duration Function()? elapsed})
    : _elapsed = elapsed ?? _monotonic;
  static final _clock = Stopwatch()..start();
  static Duration _monotonic() => _clock.elapsed;
  final Duration Function() _elapsed;
  Duration? _lastHealthy;
  int failures = 0;
  void healthy() {
    _lastHealthy = _elapsed();
    failures = 0;
  }

  void reset() {
    _lastHealthy = null;
    failures = 0;
  }

  bool missed() {
    _lastHealthy ??= _elapsed();
    failures++;
    return failures >= 3 &&
        _elapsed() - _lastHealthy! >= const Duration(seconds: 20);
  }
}
