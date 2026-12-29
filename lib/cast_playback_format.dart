import 'package:dart_cast/dart_cast.dart';

import 'models.dart';
import 'app_failure.dart';

class CastPlaybackFormat {
  const CastPlaybackFormat._();

  static CastMediaType fromPlan(PlaybackPlan plan) {
    final mime = plan.mimeType.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'application/vnd.apple.mpegurl' ||
      'application/x-mpegurl' ||
      'audio/mpegurl' ||
      'audio/x-mpegurl' => CastMediaType.hls,
      'video/mp4' || 'application/mp4' => CastMediaType.mp4,
      'video/x-matroska' || 'video/matroska' => CastMediaType.mkv,
      'video/mp2t' => CastMediaType.mpegTs,
      '' || 'application/octet-stream' => fromUrl(plan.url),
      _ => throw AppFailure('此媒體格式目前不支援直接投放'),
    };
  }

  /// 依回應 Content-Type 判定容器；空值或未知回傳 null。
  static CastMediaType? fromContentType(String mimeType) {
    final mime = mimeType.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'video/mp4' || 'application/mp4' => CastMediaType.mp4,
      'video/x-matroska' || 'video/matroska' => CastMediaType.mkv,
      'video/mp2t' => CastMediaType.mpegTs,
      'application/vnd.apple.mpegurl' ||
      'application/x-mpegurl' ||
      'audio/mpegurl' ||
      'audio/x-mpegurl' => CastMediaType.hls,
      _ => null,
    };
  }

  static CastMediaType fromUrl(String rawUrl) {
    final path = Uri.tryParse(rawUrl)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mp4') || path.endsWith('.m4v')) {
      return CastMediaType.mp4;
    }
    if (path.endsWith('.mkv')) return CastMediaType.mkv;
    if (path.endsWith('.ts')) return CastMediaType.mpegTs;
    return CastMediaType.hls;
  }

  /// Chromecast 與 DLNA 載入失敗時一律啟動一次 H.264 相容轉碼重試：
  /// 除 HLS 外，MKV 內嵌 HEVC／AV1 等舊電視不支援的編碼也能由此路救援。
  static bool shouldRetryWithH264({
    required CastProtocol protocol,
    required CastMediaType mediaType,
    required SessionState state,
  }) =>
      (protocol == CastProtocol.chromecast || protocol == CastProtocol.dlna) &&
      state != SessionState.disconnected;
}
