import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

import 'app_failure.dart';
import 'app_diagnostics.dart';
import 'app_shutdown.dart';
import 'models.dart';
import 'playback_loader.dart';
import 'playback_preloader.dart';
import 'playback_recovery.dart';
import 'playback_repository.dart';
import 'playback_session_controller.dart';

enum PlaybackPhase { preparing, opening, ready, failed, closing, closed }

class PlaybackSnapshot {
  const PlaybackSnapshot({
    required this.index,
    required this.phase,
    this.openedIndex = -1,
    this.message = '正在準備播放',
    this.error,
    this.localFailure = false,
  });
  final int index, openedIndex;
  final PlaybackPhase phase;
  final String message;
  final String? error;
  final bool localFailure;
  bool get loading =>
      phase == PlaybackPhase.preparing || phase == PlaybackPhase.opening;
}

class PlaybackOpenResult {
  const PlaybackOpenResult(this.generation, this.plan, this.casting);
  final int generation;
  final PlaybackPlan plan;
  final bool casting;
}

class PlaybackCommandFailure implements Exception {
  const PlaybackCommandFailure(this.cause, this.generation, this.recoverable);
  final Object cause;
  final int generation;
  final bool recoverable;
  @override
  String toString() => cause.toString();
}

class PlaybackController extends ChangeNotifier {
  PlaybackController({
    required this.repository,
    required this.player,
    required this.detail,
    required int initialIndex,
    required this._isAllowed,
    void Function(Episode, PlaybackPlan)? onPlanReady,
    bool Function(PlaybackPlan)? isPlanInUse,
  }) : _state = PlaybackSnapshot(
         index: initialIndex,
         phase: PlaybackPhase.preparing,
       ) {
    _loader = PlaybackLoader(repository, release: _release);
    preloader = PlaybackPreloader(
      repository,
      onPlanReady: onPlanReady,
      isPlanInUse: isPlanInUse,
    );
  }

  final PlaybackRepository repository;
  final Player player;
  final DramaDetail detail;
  final bool Function() _isAllowed;
  final _session = PlaybackSessionController();
  final _recovery = PlaybackRecovery();
  final _requests = <Future<void>>{};
  final _released = <String>{};
  final _pendingRelease = <String>{};
  final _releasing = <String, Future<void>>{};
  final _shutdown = ShutdownSteps(
    onStage: (label) => ShutdownCoordinator.current.stage.value = label,
  );
  late final PlaybackLoader _loader;
  late final PlaybackPreloader preloader;
  PlaybackSnapshot _state;
  bool _closed = false, _disposed = false;

  PlaybackSnapshot get state => _state;
  PlaybackPlan? get plan => _session.plan;
  int get generation => _session.generation;
  bool get closed => _closed;
  bool isCurrent(int ticket) =>
      !_closed && _session.isCurrent(ticket) && _isAllowed();
  Future<void> serialize(Future<void> Function() operation) =>
      _session.serialize(operation);
  void invalidate() => _session.invalidate();
  Future<void> releaseCurrent() => _session.releaseCurrent(_release);

  void _publish(PlaybackSnapshot state) {
    _state = state;
    if (!_disposed) notifyListeners();
  }

  void markStopped() => _publish(
    PlaybackSnapshot(
      index: _state.index,
      phase: _state.phase == PlaybackPhase.ready
          ? PlaybackPhase.failed
          : _state.phase,
      message: _state.message,
      error: _state.error,
      localFailure: _state.localFailure,
    ),
  );

  void fail(String message, {bool local = false}) {
    if (_closed) return;
    _publish(
      PlaybackSnapshot(
        index: _state.index,
        openedIndex: _state.openedIndex,
        phase: PlaybackPhase.failed,
        error: message,
        localFailure: local,
      ),
    );
  }

  PlaybackRecoveryAction recoveryAction() {
    final current = plan;
    if (current == null || current.local) return PlaybackRecoveryAction.stop;
    return _recovery.next(
      current,
      credentialsExpired:
          current.expiresAt > 0 &&
          current.expiresAt <= DateTime.now().millisecondsSinceEpoch,
    );
  }

  bool refreshExpired() => _recovery.refreshExpired();

  Future<void> _release(String session) {
    if (_released.contains(session)) return Future<void>.value();
    return _releasing.putIfAbsent(session, () {
      _pendingRelease.add(session);
      return Future<void>.sync(() => repository.release(session))
          .then((_) {
            _released.add(session);
            _pendingRelease.remove(session);
          })
          .whenComplete(() {
            _releasing.remove(session);
          });
    });
  }

  Future<void> _releaseTemporary(PlaybackPlan? temporary) async {
    if (temporary == null || temporary.session == plan?.session) return;
    await _release(temporary.session);
  }

  Future<void> stopAndRelease(Future<void> Function() saveProgress) {
    final ticket = generation;
    return serialize(() async {
      if (!isCurrent(ticket)) return;
      await saveProgress();
      if (!isCurrent(ticket)) return;
      await player.stop();
      markStopped();
      await releaseCurrent();
    });
  }

  Future<bool> acceptCast(
    int ticket,
    PlaybackPlan original,
    PlaybackPlan selected,
  ) async {
    if (!isCurrent(ticket) || !identical(plan, original)) {
      await _releaseTemporary(selected);
      return false;
    }
    if (original.session != selected.session) _released.add(original.session);
    _session.install(selected);
    return true;
  }

  Future<PlaybackOpenResult?> open(
    int index, {
    required int quality,
    required double position,
    required bool localOnly,
    required bool online,
    required Future<void> Function() saveProgress,
    required Future<void> Function() applySpeed,
    required Future<void> Function(PlaybackPlan) applyTracks,
    required bool Function() shouldPlay,
    required bool Function() casting,
    required Future<PlaybackPlan> Function(PlaybackPlan) openCast,
    PlaybackRecoveryAction? recoveryAction,
    PlaybackPlan? warmed,
  }) {
    final request = _open(
      index,
      quality: quality,
      position: position,
      localOnly: localOnly,
      online: online,
      saveProgress: saveProgress,
      applySpeed: applySpeed,
      applyTracks: applyTracks,
      shouldPlay: shouldPlay,
      casting: casting,
      openCast: openCast,
      recoveryAction: recoveryAction,
      warmed: warmed,
    );
    final settled = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _requests.add(settled);
    unawaited(settled.whenComplete(() => _requests.remove(settled)));
    return request;
  }

  Future<PlaybackOpenResult?> _open(
    int index, {
    required int quality,
    required double position,
    required bool localOnly,
    required bool online,
    required Future<void> Function() saveProgress,
    required Future<void> Function() applySpeed,
    required Future<void> Function(PlaybackPlan) applyTracks,
    required bool Function() shouldPlay,
    required bool Function() casting,
    required Future<PlaybackPlan> Function(PlaybackPlan) openCast,
    PlaybackRecoveryAction? recoveryAction,
    PlaybackPlan? warmed,
  }) async {
    if (_closed ||
        !_isAllowed() ||
        index < 0 ||
        index >= detail.episodes.length) {
      await _releaseTemporary(warmed);
      return null;
    }
    final failedPlan = recoveryAction == PlaybackRecoveryAction.refresh
        ? plan
        : null;
    final ticket = _session.begin();
    if (recoveryAction == null) _recovery.reset();
    _publish(
      PlaybackSnapshot(
        index: index,
        openedIndex: _state.openedIndex,
        phase: PlaybackPhase.preparing,
        message: switch (recoveryAction) {
          PlaybackRecoveryAction.alternative => '正在切換備用線路',
          PlaybackRecoveryAction.refresh => '正在重新取得播放地址',
          _ => '正在準備播放',
        },
      ),
    );
    PlaybackPlan? retained, prepared, selected;
    bool castAttempt = false;
    try {
      await serialize(() async {
        if (!isCurrent(ticket)) return;
        await saveProgress();
        if (!isCurrent(ticket)) return;
        await player.stop();
        markStopped();
        if (!isCurrent(ticket)) return;
        if (recoveryAction == PlaybackRecoveryAction.alternative) {
          retained = _session.detach();
        } else {
          await releaseCurrent();
        }
      });
      if (!isCurrent(ticket)) return null;
      prepared = retained != null
          ? await _loader.fallback(
              retained!,
              drama: detail.drama,
              episode: detail.episodes[index],
              online: online,
            )
          : warmed != null
          ? await _loader.use(
              warmed,
              drama: detail.drama,
              episode: detail.episodes[index],
              online: online,
            )
          : await _loader.load(
              detail.drama,
              detail.episodes[index],
              quality: quality,
              localOnly: localOnly,
              online: online,
              failedPlan: failedPlan,
            );
      if (prepared == null) return null;
      final ready = prepared;
      await serialize(() async {
        if (!isCurrent(ticket)) return;
        if (ready.url.isEmpty) throw AppFailure('站源未回傳播放位址，請重試');
        _publish(
          PlaybackSnapshot(
            index: index,
            phase: PlaybackPhase.opening,
            message: _state.message,
          ),
        );
        castAttempt = casting();
        if (castAttempt) {
          selected = await openCast(ready);
          if (selected!.session != ready.session) _released.add(ready.session);
          _session.install(selected!);
        } else {
          _session.install(ready);
          selected = ready;
          final platform = player.platform;
          if (platform is NativePlayer) {
            await platform.setProperty(
              'demuxer-lavf-o',
              [
                'seg_max_retry=3',
                'strict=experimental',
                'allowed_extensions=ALL',
                ready.local
                    ? 'protocol_whitelist=[file,crypto,data]'
                    : 'protocol_whitelist=[http,https,tcp,tls,crypto,data,file]',
                if (ready.decryptionKey.isNotEmpty)
                  'decryption_key=${ready.decryptionKey}',
              ].join(','),
            );
            await platform.setProperty('network-timeout', '20');
          }
          if (!isCurrent(ticket)) return;
          final media = Media(
            ready.url,
            httpHeaders: ready.headers,
            start: position > 0
                ? Duration(milliseconds: (position * 1000).round())
                : null,
          );
          try {
            await player.open(media, play: shouldPlay());
          } catch (_) {
            if (!isCurrent(ticket) ||
                ready.decryptionKey.isEmpty ||
                platform is! NativePlayer)
              rethrow;
            await platform.setProperty(
              'demuxer-lavf-o',
              [
                'seg_max_retry=3',
                'strict=experimental',
                'allowed_extensions=ALL',
                ready.local
                    ? 'protocol_whitelist=[file,crypto,data]'
                    : 'protocol_whitelist=[http,https,tcp,tls,crypto,data,file]',
              ].join(','),
            );
            if (!isCurrent(ticket)) return;
            await player.open(media, play: shouldPlay());
          }
          if (!isCurrent(ticket)) return;
          await applySpeed();
          try {
            await applyTracks(ready);
          } catch (error) {
            AppDiagnostics.record('track_restore_failed', message: error);
          }
        }
        if (isCurrent(ticket)) {
          _publish(
            PlaybackSnapshot(
              index: index,
              openedIndex: index,
              phase: PlaybackPhase.ready,
            ),
          );
        }
      });
      if (!isCurrent(ticket) || selected == null) return null;
      return PlaybackOpenResult(ticket, selected!, castAttempt);
    } catch (error, stack) {
      final recoverable =
          !castAttempt && prepared != null && identical(plan, prepared);
      if (isCurrent(ticket)) {
        _publish(
          PlaybackSnapshot(
            index: index,
            openedIndex: _state.openedIndex,
            phase: PlaybackPhase.failed,
          ),
        );
      }
      Error.throwWithStackTrace(
        PlaybackCommandFailure(error, ticket, recoverable),
        stack,
      );
    } finally {
      for (final temporary in [warmed, retained, prepared]) {
        try {
          await _releaseTemporary(temporary);
        } catch (error) {
          AppDiagnostics.record('playback_cleanup_failed', message: error);
        }
      }
    }
  }

  void stopAccepting() {
    _closed = true;
    invalidate();
    _publish(
      PlaybackSnapshot(
        index: _state.index,
        openedIndex: _state.openedIndex,
        phase: PlaybackPhase.closing,
      ),
    );
  }

  Future<void> closePreparation() async {
    final cleanup = CleanupBatch();
    await cleanup.attempt(
      '取消播放解析',
      () => _shutdown.run('loader', '正在取消播放解析', _loader.close),
    );
    await cleanup.attempt(
      '回收預載資源',
      () => _shutdown.run('preloader', '正在回收預載資源', preloader.close),
    );
    await cleanup.attempt(
      '等待播放操作',
      () => _shutdown.run('commands', '正在等待播放操作', () async {
        await Future.wait(_requests.toList());
        await _session.pendingOperations.catchError((Object _) {});
      }),
    );
    cleanup.check();
  }

  Future<void> releaseResources() async {
    await releaseCurrent();
    for (final session in _pendingRelease.toList()) {
      await _release(session);
    }
    _publish(
      PlaybackSnapshot(index: _state.index, phase: PlaybackPhase.closed),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
