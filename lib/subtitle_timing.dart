import 'package:media_kit/media_kit.dart';

class SubtitleTiming {
  static const limitSeconds = 10.0;
  double offsetSeconds = 0;

  void shift(double delta) => offsetSeconds = (offsetSeconds + delta).clamp(
    -limitSeconds,
    limitSeconds,
  );

  void reset() => offsetSeconds = 0;

  Future<void> apply(Player player) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('sub-delay', offsetSeconds.toStringAsFixed(2));
    }
  }
}
