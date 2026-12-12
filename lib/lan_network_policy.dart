enum LanNetworkChange { initial, unchanged, changed, resumed }

enum LanDiscoveryAction { none, start, stop }

class LanNetworkObservation {
  LanNetworkObservation({Duration Function()? elapsed})
    : _elapsed = elapsed ?? (Stopwatch()..start()).elapsedGetter;
  final Duration Function() _elapsed;
  String? _signature;
  Duration? _last;
  Duration get elapsed => _elapsed();
  void reset() {
    _signature = null;
    _last = null;
  }

  LanNetworkChange observe(Iterable<String> addresses, {int revision = 0}) {
    final sorted = addresses.toSet().toList()..sort();
    final signature = '$revision:${sorted.join('|')}';
    final now = elapsed, previous = _last;
    _last = now;
    final old = _signature;
    _signature = signature;
    if (old == null) return LanNetworkChange.initial;
    if (old != signature) return LanNetworkChange.changed;
    if (previous != null && now - previous > const Duration(seconds: 30)) {
      return LanNetworkChange.resumed;
    }
    return LanNetworkChange.unchanged;
  }
}

extension on Stopwatch {
  Duration elapsedGetter() => elapsed;
}

class LanDiscoverySchedule {
  LanDiscoverySchedule({Duration Function()? elapsed})
    : _elapsed = elapsed ?? (Stopwatch()..start()).elapsedGetter;
  final Duration Function() _elapsed;
  Duration? _started;
  Duration _next = Duration.zero;
  void started() {
    _started = _elapsed();
  }

  void stopped() {
    _started = null;
    _next = _elapsed() + const Duration(seconds: 40);
  }

  void reset() {
    _started = null;
    _next = Duration.zero;
  }

  LanDiscoveryAction next({
    required bool discovering,
    required bool connected,
    required bool unhealthy,
  }) {
    final now = _elapsed();
    if (!discovering) {
      return !connected || unhealthy || now >= _next
          ? LanDiscoveryAction.start
          : LanDiscoveryAction.none;
    }
    _started ??= now;
    return connected &&
            !unhealthy &&
            now - _started! >= const Duration(seconds: 20)
        ? LanDiscoveryAction.stop
        : LanDiscoveryAction.none;
  }
}
