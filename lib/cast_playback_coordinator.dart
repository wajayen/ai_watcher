import 'package:dart_cast/dart_cast.dart';

import 'cast_controller.dart';
import 'models.dart';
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
  }) async {
    var selectedPlan = plan;
    if (!plan.local) {
      try {
        final local = await repository.localPlayback(drama, episode);
        if (local?.local == true) selectedPlan = local!;
      } catch (_) {}
    }

    try {
      await controller.cast(
        device,
        selectedPlan,
        title: '${drama.title} · 第 ${episode.number} 集',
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
