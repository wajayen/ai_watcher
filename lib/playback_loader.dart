import 'app_failure.dart';
import 'models.dart';
import 'playback_repository.dart';

class PlaybackLoader {
  PlaybackLoader(this.repository, {Future<void> Function(String)? release})
    : _release = release ?? repository.release;

  final PlaybackRepository repository;
  final Future<void> Function(String) _release;
  int _generation = 0;
  bool _closed = false;

  Future<PlaybackPlan?> load(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool localOnly = false,
    bool online = false,
    PlaybackPlan? failedPlan,
  }) => _load(() async {
    if (online) {
      return repository.resolveOnline(drama, episode, quality: quality);
    }
    if (localOnly) {
      final plan = await repository.preferredDownloadedPlayback(drama, episode);
      if (plan == null || !(plan.local || plan.origin == PlaybackOrigin.lan)) {
        throw AppFailure('本機或區網影片無法使用，請確認檔案與裝置連線後重試。', code: 'local_media');
      }
      return plan;
    }
    if (failedPlan != null) {
      return repository.recoverPlayback(
        failedPlan,
        drama,
        episode,
        quality: quality,
      );
    }
    return repository.resolve(drama, episode, quality: quality);
  });

  Future<PlaybackPlan?> fallback(
    PlaybackPlan current, {
    Drama? drama,
    Episode? episode,
    bool online = false,
  }) => _load(() async {
    if (!online && drama != null && episode != null) {
      final downloaded = await repository.preferredDownloadedPlayback(
        drama,
        episode,
      );
      if (downloaded != null) return downloaded;
    }
    return repository.fallback(current);
  });

  Future<PlaybackPlan?> use(
    PlaybackPlan prepared, {
    Drama? drama,
    Episode? episode,
    bool online = false,
  }) => _load(() async {
    if (online || drama == null || episode == null) return prepared;
    final selected =
        await repository.preferredDownloadedPlayback(
          drama,
          episode,
          current: prepared,
        ) ??
        prepared;
    if (!identical(selected, prepared)) {
      try {
        await _release(prepared.session);
      } catch (_) {
        await _release(selected.session);
        rethrow;
      }
    }
    return selected;
  });

  Future<PlaybackPlan?> _load(Future<PlaybackPlan> Function() resolve) async {
    if (_closed) {
      return null;
    }
    final generation = ++_generation;
    try {
      await repository.cancelPlayback();
      if (_closed || generation != _generation) {
        return null;
      }
      final plan = await resolve();
      if (_closed || generation != _generation) {
        await _release(plan.session);
        return null;
      }
      return plan;
    } catch (_) {
      if (_closed || generation != _generation) {
        return null;
      }
      rethrow;
    }
  }

  Future<void> close() async {
    _closed = true;
    _generation++;
    await repository.cancelPlayback();
  }
}
