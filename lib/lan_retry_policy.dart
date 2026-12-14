import 'dart:math';

class _RetryEndpoint {
  int failures = 0;
  Duration next = Duration.zero;
}

class _RetryPeer {
  int failures = 0;
  bool blocked = false;
  Duration next = Duration.zero;
  final endpoints = <String, _RetryEndpoint>{};
  Set<String> observed = {};
  String? lastGood;
}

class LanRetryPolicy {
  LanRetryPolicy({Duration Function()? elapsed, double Function()? random})
    : _elapsed = elapsed ?? (Stopwatch()..start()).readElapsed,
      _random = random ?? Random().nextDouble;
  final Duration Function() _elapsed;
  final double Function() _random;
  final _peers = <String, _RetryPeer>{};
  static bool terminal(String code) => {
    'lan_identity',
    'lan_session',
    'lan_protocol',
    'lan_account',
  }.contains(code);
  static bool busy(String code) => {
    'native_busy',
    'queue_timeout',
    'lan_local_busy',
    'lan_busy',
  }.contains(code);
  _RetryPeer _peer(String id) {
    final existing = _peers.remove(id);
    if (existing != null) {
      _peers[id] = existing;
      return existing;
    }
    if (_peers.length >= 64) _peers.remove(_peers.keys.first);
    return _peers[id] = _RetryPeer();
  }

  Duration _delay(int failures) {
    final base = min(300, 15 * (1 << min(max(0, failures - 1), 5)));
    return Duration(
      milliseconds: min(
        300000,
        (base * 1000 * (1 + .2 * _random().clamp(0, 1))).round(),
      ),
    );
  }

  void observe(String id, Iterable<String> addresses) {
    final state = _peer(id), fresh = addresses.take(16).toSet();
    if (state.observed.isNotEmpty &&
        fresh.difference(state.observed).isNotEmpty &&
        !state.blocked) {
      state.next = _elapsed();
    }
    state.observed = fresh;
    state.endpoints.removeWhere((address, _) => !fresh.contains(address));
  }

  bool ready(String id) {
    final state = _peer(id), now = _elapsed();
    return !state.blocked &&
        now >= state.next &&
        state.observed.any(
          (address) => now >= (state.endpoints[address]?.next ?? Duration.zero),
        );
  }

  Duration remaining(String id) {
    final delta = _peer(id).next - _elapsed();
    return delta.isNegative ? Duration.zero : delta;
  }

  void manual(String id) {
    final state = _peer(id);
    state.blocked = false;
    state.failures = 0;
    state.next = _elapsed();
  }

  List<String> candidates(
    String id,
    Iterable<String> addresses, {
    required bool automatic,
  }) {
    final state = _peer(id),
        now = _elapsed(),
        ordered = addresses.toSet().take(16).toList();
    final priority = {for (var i = 0; i < ordered.length; i++) ordered[i]: i};
    final result = ordered
        .where(
          (address) =>
              !automatic ||
              now >= (state.endpoints[address]?.next ?? Duration.zero),
        )
        .toList();
    int score(String address) =>
        state.lastGood == address &&
            (state.endpoints[address]?.failures ?? 0) == 0
        ? -1
        : state.endpoints[address]?.failures ?? 0;
    result.sort((a, b) {
      final value = score(a).compareTo(score(b));
      return value != 0 ? value : priority[a]!.compareTo(priority[b]!);
    });
    return result.take(automatic ? 2 : 16).toList();
  }

  void endpointFailed(String id, String address) {
    final state = _peer(id),
        endpoint = state.endpoints.putIfAbsent(address, () => _RetryEndpoint());
    endpoint.failures = min(30, endpoint.failures + 1);
    endpoint.next = _elapsed() + _delay(endpoint.failures);
  }

  void failed(String id, String code) {
    final state = _peer(id);
    if (terminal(code)) {
      state.blocked = true;
      return;
    }
    if (busy(code)) {
      state.next = _elapsed() + const Duration(seconds: 5);
      return;
    }
    state.failures = min(30, state.failures + 1);
    state.next = _elapsed() + _delay(state.failures);
  }

  void succeeded(String id, String address) {
    final state = _peer(id);
    state.failures = 0;
    state.next = _elapsed();
    state.blocked = false;
    state.lastGood = address;
    state.endpoints.remove(address);
  }

  void networkChanged() {
    for (final state in _peers.values) {
      if (state.blocked) continue;
      state.next = _elapsed();
      for (final endpoint in state.endpoints.values) {
        endpoint.next = _elapsed();
      }
    }
  }

  void forget(String id) => _peers.remove(id);
  void clear() => _peers.clear();
}

extension on Stopwatch {
  Duration readElapsed() => elapsed;
}
