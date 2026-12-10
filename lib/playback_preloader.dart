import 'dart:async';

import 'package:flutter/foundation.dart';

import 'app_failure.dart';
import 'playback_repository.dart';
import 'models.dart';

class PlaybackPreloader extends ChangeNotifier {
  PlaybackPreloader(
    this.repository, {
    DateTime Function()? now,
    void Function(Episode episode, PlaybackPlan plan)? onPlanReady,
    bool Function(PlaybackPlan plan)? isPlanInUse,
  }) : _now = now ?? DateTime.now,
       _onPlanReady = onPlanReady,
       _isPlanInUse = isPlanInUse;

  final PlaybackRepository repository;
  final DateTime Function() _now;
  final void Function(Episode episode, PlaybackPlan plan)? _onPlanReady;
  final bool Function(PlaybackPlan plan)? _isPlanInUse;
  final Map<String, PlaybackPlan> _ready = {};
  final Map<String, DateTime> _expiries = {};
  Timer? _delay;
  Future<void> _releases = Future<void>.value();
  final _unreleased = <String, PlaybackPlan>{};
  Completer<void>? _inFlight;
  DateTime _retryAt = DateTime(2000);
  int _generation = 0;
  bool _closed = false, loading = false;
  String error = '';
  void _release(PlaybackPlan plan) {
    _unreleased[plan.session] = plan;
    _releases = _releases.catchError((Object _) {}).then((_) async {
      await repository.release(plan.session);
      _unreleased.remove(plan.session);
    });
    unawaited(_releases.catchError((Object _) {}));
  }

  String get status {
    if (_ready.isNotEmpty) {
      final bytes = _ready.values.fold<int>(
        0,
        (total, plan) => total + plan.prefetchedBytes.toInt(),
      );
      return '已準備 ${_ready.length} 集${bytes > 0 ? ' · 預先取得 ${(bytes / 1024).ceil()} KB' : ''}';
    }
    if (loading || _delay != null) return '正在準備下一集';
    return error.isNotEmpty ? '下一集預先載入暫不可用，切換時會重新取得' : '播放後段提前準備下一集';
  }

  String _key(Drama drama, Episode episode, int quality, bool online) =>
      '${drama.id}\u0000${episode.identity}\u0000$quality\u0000$online';

  void prepare(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
    bool immediate = false,
  }) => prepareEpisodes(
    drama,
    [episode],
    quality: quality,
    online: online,
    immediate: immediate,
  );

  void prepareEpisodes(
    Drama drama,
    List<Episode> episodes, {
    int quality = 0,
    bool online = false,
    bool immediate = false,
    Duration refreshBefore = Duration.zero,
  }) {
    if (_closed) return;
    final keys = episodes
        .map((episode) => _key(drama, episode, quality, online))
        .toSet();
    for (final key in _ready.keys.toList()) {
      final expiry = _expiries[key] ?? DateTime(2000);
      final plan = _ready[key]!;
      final inUse = _isPlanInUse?.call(plan) ?? false;
      if (!keys.contains(key) ||
          (!inUse && !expiry.isAfter(_now().add(refreshBefore)))) {
        _release(_ready.remove(key)!);
        _expiries.remove(key);
      }
    }
    final missing = episodes
        .where(
          (episode) =>
              !_ready.containsKey(_key(drama, episode, quality, online)),
        )
        .toList();
    if (missing.isEmpty ||
        loading ||
        _delay != null ||
        _now().isBefore(_retryAt)) {
      return;
    }
    final ticket = _generation;
    _delay = Timer(
      immediate ? Duration.zero : const Duration(milliseconds: 600),
      () async {
        _delay = null;
        loading = true;
        final idle = _inFlight = Completer<void>();
        notifyListeners();
        try {
          for (final episode in missing) {
            if (_closed || ticket != _generation) return;
            PlaybackPlan? plan;
            try {
              plan = await repository.preload(
                drama,
                episode,
                quality: quality,
                online: online,
              );
              if (_closed || ticket != _generation) {
                if (plan != null) _release(plan);
                return;
              }
              if (plan == null || plan.url.isEmpty) {
                throw AppFailure('未取得預先載入結果');
              }
              var expires = _now().add(const Duration(minutes: 2));
              if (plan.expiresAt > 0) {
                final authorizationExpiry = DateTime.fromMillisecondsSinceEpoch(
                  plan.expiresAt,
                ).subtract(const Duration(seconds: 5));
                if (authorizationExpiry.isBefore(expires)) {
                  expires = authorizationExpiry;
                }
              }
              if (!expires.isAfter(_now())) {
                _release(plan);
                throw AppFailure('下一集播放憑證即將過期');
              }
              final key = _key(drama, episode, quality, online);
              _ready[key] = plan;
              _expiries[key] = expires;
              error = '';
              _onPlanReady?.call(episode, plan);
            } catch (failure) {
              if (_closed || ticket != _generation) return;
              error = failure.toString();
              _retryAt = _now().add(const Duration(seconds: 30));
              break;
            }
          }
        } finally {
          idle.complete();
          if (!_closed && ticket == _generation) {
            loading = false;
            notifyListeners();
          }
        }
      },
    );
    notifyListeners();
  }

  PlaybackPlan? take(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
    bool preserveOthers = false,
  }) {
    final key = _key(drama, episode, quality, online);
    final plan = _ready.remove(key);
    final valid =
        _now().isBefore(_expiries[key] ?? DateTime(2000)) ||
        (plan != null && (_isPlanInUse?.call(plan) ?? false));
    _expiries.remove(key);
    final result = valid ? plan : null;
    if (!valid && plan != null) _release(plan);
    if (!preserveOthers) clear();
    return result;
  }

  PlaybackPlan? peek(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) {
    final key = _key(drama, episode, quality, online);
    if (!_now().isBefore(_expiries[key] ?? DateTime(2000))) return null;
    return _ready[key];
  }

  void pause() {
    final changed = loading || _delay != null;
    _generation++;
    _delay?.cancel();
    _delay = null;
    if (loading) {
      unawaited(repository.cancelPreload().catchError((Object _) {}));
    }
    loading = false;
    if (changed && !_closed) notifyListeners();
  }

  void clear() {
    pause();
    final old = _ready.values.toList();
    _ready.clear();
    _expiries.clear();
    _retryAt = DateTime(2000);
    error = '';
    for (final plan in old) {
      _release(plan);
    }
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    clear();
    super.dispose();
  }

  Future<void> close() async {
    _closed = true;
    clear();
    await repository.cancelPreload();
    await _inFlight?.future;
    await _releases.catchError((Object _) {});
    for (final plan in _unreleased.values.toList()) {
      await repository.release(plan.session);
      _unreleased.remove(plan.session);
    }
  }
}
