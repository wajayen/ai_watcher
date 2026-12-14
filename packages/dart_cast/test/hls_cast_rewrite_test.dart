import 'package:test/test.dart';

import 'package:dart_cast/src/core/hls_parser.dart';

void main() {
  group('HLS cast rewrite', () {
    test('adds a media extension for obfuscated segment URLs', () {
      const source = 'https://cdn.example/video/segment.jpg?token=fixture';
      const playlist = '#EXTM3U\n#EXTINF:6,\n$source\n';
      final rewritten = HlsParser.rewritePlaylist(
        playlist,
        'https://cdn.example/video/master.m3u8',
        'http://192.0.2.1:8234',
        'session',
      );
      final segment = Uri.parse(rewritten.split('\n').last);

      expect(segment.path, '/stream/session/seg1.ts');
      expect(segment.queryParameters['url'], source);
    });

    test('keeps fMP4 segment and initialization URLs routed through proxy', () {
      const init = 'https://cdn.example/video/init.bin';
      const segmentUrl = 'https://cdn.example/video/chunk.bin?part=2';
      const playlist =
          '#EXTM3U\n#EXT-X-MAP:URI="$init"\n#EXTINF:4,\n$segmentUrl\n';
      final rewritten = HlsParser.rewritePlaylist(
        playlist,
        'https://cdn.example/video/master.m3u8',
        'http://192.0.2.1:8234',
        'session',
      );
      final lines = rewritten.split('\n');
      final initUri = Uri.parse(
        RegExp(r'URI="([^"]+)"').firstMatch(lines[1])!.group(1)!,
      );
      final segment = Uri.parse(lines[3]);

      expect(initUri.queryParameters['url'], init);
      expect(segment.path, '/stream/session/seg1.m4s');
      expect(segment.queryParameters['url'], segmentUrl);
    });
  });
}
