import 'package:media_kit/media_kit.dart';

/// 播放頁的字幕外觀設定，套用時寫入 mpv 的 sub-* 屬性。
class SubtitleAppearance {
  static const double minScale = 0.6;
  static const double maxScale = 2.0;
  static const double minOutline = 0.0;
  static const double maxOutline = 4.0;
  static const int minBackgroundAlpha = 0;
  static const int maxBackgroundAlpha = 255;
  static const int minPosition = 0;
  static const int maxPosition = 100;
  static const List<int> presetColors = <int>[
    0xFFFFFFFF,
    0xFFFFF2C4,
    0xFF7FD1AE,
    0xFF8AB4F8,
    0xFFFF8A80,
    0xFFD0BCFF,
  ];

  double scale = 1.0;
  int color = 0xFFFFFFFF;
  int outlineColor = 0xFF000000;
  double outline = 1.0;
  int backgroundAlpha = 0;
  int position = 92;

  void reset() {
    scale = 1.0;
    color = 0xFFFFFFFF;
    outlineColor = 0xFF000000;
    outline = 1.0;
    backgroundAlpha = 0;
    position = 92;
  }

  String hexColor(int value) =>
      '0x${value.toRadixString(16).padLeft(8, '0').toUpperCase()}';

  Future<void> apply(Player player) async {
    final platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('sub-scale', scale.toStringAsFixed(2));
      await platform.setProperty('sub-color', hexColor(color));
      await platform.setProperty('sub-border-color', hexColor(outlineColor));
      await platform.setProperty('sub-border-size', outline.toStringAsFixed(2));
      await platform.setProperty('sub-bg-alpha', backgroundAlpha.toString());
      await platform.setProperty('sub-pos', position.toString());
    }
  }
}
