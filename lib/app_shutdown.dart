import 'package:flutter/foundation.dart';

class ShutdownCoordinator {
  static final current = ShutdownCoordinator();
  final active = ValueNotifier(false);
  final _participants = <Object, (int, Future<void> Function())>{};
  final _completed = <Object>{};
  Future<void>? _closing;

  void register(Object owner, int phase, Future<void> Function() close) {
    _participants[owner] = (phase, close);
    _completed.remove(owner);
  }

  void unregister(Object owner) {
    _participants.remove(owner);
    _completed.remove(owner);
  }

  Future<void> close() =>
      _closing ??= _close().catchError((Object error, StackTrace stack) {
        _closing = null;
        active.value = false;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _close() async {
    active.value = true;
    await settle();
  }

  Future<void> settle() async {
    final entries = _participants.entries.toList()
      ..sort((a, b) => a.value.$1.compareTo(b.value.$1));
    for (final entry in entries) {
      if (_completed.contains(entry.key)) continue;
      await entry.value.$2();
      _completed.add(entry.key);
    }
  }
}
