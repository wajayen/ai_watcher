import 'cast_tracks.dart';
import 'package:dart_cast/dart_cast.dart';
import 'movie_stream.dart';

import 'cast_controller.dart';
import 'models.dart';
import 'app_failure.dart';
import 'playback_repository.dart';

class CastPlaybackCoordinator {
  CastPlaybackCoordinator(this.repository, this.controller);

  final PlaybackRepository repository;
  final CastController controller;

  Future<PlaybackPlan> play({
    required CastDevice device,
    required PlaybackPlan plan,
    required Drama drama,
    required Episode episode,
    required Duration position,
    required Duration fallbackDuration,
    bool Function()? isCurrent,
    CastTrackSelection tracks = const CastTrackSelection(),
  }) async {
    if (isCurrent?.call() == false) throw StateError('播放內容已變更，請重新投放');
    if (!repository.canUseDownloadedPlayback &&
        (plan.local || plan.origin == PlaybackOrigin.lan)) {
      throw AppFailure('目前使用者沒有使用下載影片的權限');
    }
    final selectedPlan =
        await repository.preferredDownloadedPlayback(
          drama,
          episode,
          current: plan,
        ) ??
        plan;

    try {
      if (isCurrent?.call() == false) throw StateError('播放內容已變更，請重新投放');
      await controller.cast(
        device,
        selectedPlan,
        tracks: tracks,
        title:
            '${drama.title} · ${episodeStreamLabel(drama.category, episode.number, movie: isMovieDrama(drama))}',
        position: position,
        duration: selectedPlan.duration > Duration.zero
            ? selectedPlan.duration
            : fallbackDuration,
      );
    } catch (_) {
      if (!identical(selectedPlan, plan)) {
        await repository.release(selectedPlan.session);
      }
      rethrow;
    }

    if (!identical(selectedPlan, plan)) {
      await repository.release(plan.session);
    }
    return selectedPlan;
  }
}
