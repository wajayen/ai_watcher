import 'package:dart_cast/dart_cast.dart';

class CastPlaybackFormat {
  const CastPlaybackFormat._();

  static CastMediaType fromUrl(String rawUrl) {
    final path = Uri.tryParse(rawUrl)?.path.toLowerCase() ?? '';
    if (path.endsWith('.mp4') || path.endsWith('.m4v')) {
      return CastMediaType.mp4;
    }
    if (path.endsWith('.mkv')) return CastMediaType.mkv;
    if (path.endsWith('.ts')) return CastMediaType.mpegTs;
    return CastMediaType.hls;
  }

  static bool shouldRetryWithH264({
    required CastProtocol protocol,
    required CastMediaType mediaType,
    required SessionState state,
  }) =>
      protocol == CastProtocol.chromecast &&
      mediaType == CastMediaType.hls &&
      state != SessionState.disconnected;
}
