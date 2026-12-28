import 'dart:async';

class LanPlaybackLeases<T> {
  LanPlaybackLeases({
    required this.isCurrent,
    required this.renewRemote,
    required this.closeLocal,
    required this.releaseRemote,
    required this.onExternalFailure,
    this.interval = const Duration(minutes: 2),
  });
  final bool Function(T) isCurrent;
  final Future<void> Function(String, T) renewRemote, releaseRemote;
  final Future<void> Function(String) closeLocal;
  final void Function(Object) onExternalFailure;
  final Duration interval;
  final _leases = <String, T>{};
  final _releases = <String, Future<void>>{};
  Timer? _timer;
  Future<void>? _renewing;
  Future<void>? _resetting;

  void add(String token, T remote) {
    if (_resetting != null || _releases.containsKey(token)) {
      throw StateError('區網租約正在釋放');
    }
    _leases[token] = remote;
    _timer ??= Timer.periodic(interval, (_) => unawaited(renew()));
  }

  Future<void> renew() => _renewing ??= _renew().whenComplete(() {
    _renewing = null;
  });
  Future<void> _renew() async {
    for (final entry in _leases.entries.toList()) {
      if (!identical(_leases[entry.key], entry.value) ||
          !isCurrent(entry.value)) {
        continue;
      }
      var failures = 0;
      while (true) {
        try {
          await renewRemote(entry.key, entry.value);
          break;
        } catch (error) {
          failures++;
          if (failures >= 2) {
            onExternalFailure(error);
            break;
          }
          await Future<void>.delayed(const Duration(seconds: 2));
          if (!identical(_leases[entry.key], entry.value) ||
              !isCurrent(entry.value)) {
            break;
          }
        }
      }
    }
  }

  Future<void> release(String token) => _releases.putIfAbsent(
    token,
    () => _release(token).whenComplete(() {
      _releases.remove(token);
    }),
  );
  Future<void> _release(String token) async {
    final remote = _leases.remove(token);
    if (_leases.isEmpty) {
      _timer?.cancel();
      _timer = null;
    }
    await _renewing;
    Object? failure;
    StackTrace? stack;
    try {
      await closeLocal(token);
    } catch (error, trace) {
      failure = error;
      stack = trace;
    }
    if (remote != null && isCurrent(remote)) {
      try {
        await releaseRemote(token, remote);
      } catch (error) {
        onExternalFailure(error);
      }
    }
    if (failure != null) Error.throwWithStackTrace(failure, stack!);
  }

  Future<void> reset() => _resetting ??= _reset().whenComplete(() {
    _resetting = null;
  });
  Future<void> _reset() async {
    _timer?.cancel();
    _timer = null;
    _leases.clear();
    await _renewing;
    await Future.wait(_releases.values.toList());
  }
}
