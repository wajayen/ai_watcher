enum PlaybackCompletionAction { ignore, recover, advance, finish }

class PlaybackCompletionPolicy {
  const PlaybackCompletionPolicy();

  static const tolerance = Duration(seconds: 2);
  static const nearEndMargin = Duration(seconds: 15);

  PlaybackCompletionAction local({
    required bool completed,
    required bool loading,
    required bool closed,
    required bool acceptsErrors,
    required bool hasError,
    required bool autoAdvance,
    required bool foreground,
    required bool panelOpen,
    required int episodeIndex,
    required int episodeCount,
    required Duration position,
    required Duration savedPosition,
    required Duration duration,
  }) {
    if (!completed || loading || closed || !acceptsErrors || hasError) {
      return PlaybackCompletionAction.ignore;
    }
    final effectivePosition = position > savedPosition
        ? position
        : savedPosition;
    if (duration > Duration.zero && effectivePosition < duration - tolerance) {
      final nearEnd =
          completed && effectivePosition >= duration - nearEndMargin;
      if (!nearEnd) return PlaybackCompletionAction.recover;
    }
    if (autoAdvance &&
        foreground &&
        !panelOpen &&
        episodeIndex + 1 < episodeCount) {
      return PlaybackCompletionAction.advance;
    }
    return PlaybackCompletionAction.finish;
  }

  PlaybackCompletionAction cast({
    required bool closed,
    required bool autoAdvance,
    required bool panelOpen,
    required int episodeIndex,
    required int episodeCount,
  }) {
    if (closed) return PlaybackCompletionAction.ignore;
    if (autoAdvance && !panelOpen && episodeIndex + 1 < episodeCount) {
      return PlaybackCompletionAction.advance;
    }
    return PlaybackCompletionAction.finish;
  }
}
