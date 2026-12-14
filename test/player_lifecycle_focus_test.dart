import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/player_screen.dart';

void main() {
  test('Windows keeps playback active when window merely loses focus', () {
    expect(
      isPlaybackForegroundState(
        AppLifecycleState.inactive,
        TargetPlatform.windows,
      ),
      isTrue,
    );
    expect(
      shouldPauseOnLifecycleState(
        AppLifecycleState.inactive,
        TargetPlatform.windows,
      ),
      isFalse,
    );
    expect(
      shouldPauseOnLifecycleState(
        AppLifecycleState.paused,
        TargetPlatform.windows,
      ),
      isTrue,
    );
  });

  test('Android and iOS still pause on inactive and paused states', () {
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      expect(
        isPlaybackForegroundState(AppLifecycleState.inactive, platform),
        isFalse,
      );
      expect(
        shouldPauseOnLifecycleState(AppLifecycleState.inactive, platform),
        isTrue,
      );
      expect(
        shouldPauseOnLifecycleState(AppLifecycleState.paused, platform),
        isTrue,
      );
    }
  });
}
