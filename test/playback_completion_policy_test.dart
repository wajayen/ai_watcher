import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/playback_completion_policy.dart';

void main() {
  const policy = PlaybackCompletionPolicy();

  test('ignores completion events while loading', () {
    expect(
      policy.local(
        completed: true,
        loading: true,
        closed: false,
        acceptsErrors: true,
        hasError: false,
        autoAdvance: true,
        foreground: true,
        panelOpen: false,
        episodeIndex: 0,
        episodeCount: 2,
        position: const Duration(minutes: 1),
        savedPosition: Duration.zero,
        duration: const Duration(minutes: 1),
      ),
      PlaybackCompletionAction.ignore,
    );
  });

  test('recovers when the receiver ends before the saved duration', () {
    expect(
      policy.local(
        completed: true,
        loading: false,
        closed: false,
        acceptsErrors: true,
        hasError: false,
        autoAdvance: true,
        foreground: true,
        panelOpen: false,
        episodeIndex: 0,
        episodeCount: 2,
        position: const Duration(seconds: 20),
        savedPosition: const Duration(seconds: 25),
        duration: const Duration(seconds: 60),
      ),
      PlaybackCompletionAction.recover,
    );
  });

  test('advances local playback within the near-end margin', () {
    expect(
      policy.local(
        completed: true,
        loading: false,
        closed: false,
        acceptsErrors: true,
        hasError: false,
        autoAdvance: true,
        foreground: true,
        panelOpen: false,
        episodeIndex: 0,
        episodeCount: 2,
        position: const Duration(seconds: 45),
        savedPosition: const Duration(seconds: 44),
        duration: const Duration(seconds: 60),
      ),
      PlaybackCompletionAction.advance,
    );
  });

  test('advances local playback when completion is at the end', () {
    expect(
      policy.local(
        completed: true,
        loading: false,
        closed: false,
        acceptsErrors: true,
        hasError: false,
        autoAdvance: true,
        foreground: true,
        panelOpen: false,
        episodeIndex: 0,
        episodeCount: 2,
        position: const Duration(seconds: 60),
        savedPosition: const Duration(seconds: 58),
        duration: const Duration(seconds: 60),
      ),
      PlaybackCompletionAction.advance,
    );
  });

  test('finishes cast playback while the episode panel is open', () {
    expect(
      policy.cast(
        closed: false,
        autoAdvance: true,
        panelOpen: true,
        episodeIndex: 0,
        episodeCount: 2,
      ),
      PlaybackCompletionAction.finish,
    );
  });
}
