import 'dart:async';

import 'package:media_kit/media_kit.dart';

class PlaybackEventCoordinator {
  PlaybackEventCoordinator({
    required Player player,
    required Stream<void> castCompleted,
    required void Function(String error) onError,
    required void Function(bool completed) onCompleted,
    required void Function() onCastCompleted,
    required void Function(Duration position) onPosition,
    required void Function() onStateChanged,
    required void Function(int width, int height) onVideoDimensions,
  }) {
    _subscriptions.add(player.stream.error.listen(onError));
    _subscriptions.add(player.stream.completed.listen(onCompleted));
    _subscriptions.add(castCompleted.listen((_) => onCastCompleted()));
    _subscriptions.add(player.stream.position.listen(onPosition));
    for (final stream in <Stream<dynamic>>[
      player.stream.duration,
      player.stream.buffer,
      player.stream.playing,
      player.stream.buffering,
      player.stream.rate,
      player.stream.completed,
    ]) {
      _subscriptions.add(stream.listen((_) => onStateChanged()));
    }
    _subscriptions.add(
      player.stream.videoParams.listen((parameters) {
        final width = parameters.dw ?? parameters.w ?? 0;
        final height = parameters.dh ?? parameters.h ?? 0;
        if (width > 0 && height > 0) onVideoDimensions(width, height);
      }),
    );
  }

  final List<StreamSubscription<dynamic>> _subscriptions = [];

  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
  }
}
