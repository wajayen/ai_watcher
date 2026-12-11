import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/app_failure.dart';
import 'package:watcher/download_media_policy.dart';
import 'package:watcher/media_pipeline.dart';

MediaProbe probe({
  String codec = 'h264',
  String pixel = 'yuv420p',
  String transfer = 'bt709',
  String subtitle = 'ass',
  bool secondAudio = true,
}) => MediaProbe({
  'streams': [
    {
      'codec_type': 'video',
      'codec_name': codec,
      'pix_fmt': pixel,
      'color_transfer': transfer,
    },
    {
      'codec_type': 'audio',
      'codec_name': 'aac',
      'channels': 2,
      'tags': {'language': 'eng'},
    },
    if (secondAudio)
      {
        'codec_type': 'audio',
        'codec_name': subtitle == 'mov_text' ? 'aac' : 'opus',
        'channels': 2,
        'tags': {'language': 'jpn'},
      },
    {
      'codec_type': 'subtitle',
      'codec_name': subtitle,
      'tags': {'language': 'eng'},
    },
  ],
  'format': {'duration': '10'},
});

void main() {
  test('MP4 policy retains all audio and compatible subtitle content', () {
    final policy = DownloadMediaPolicy(probe());
    final arguments = policy.arguments('input.mkv', 'output.mp4', '');
    expect(arguments, containsAllInOrder(['-map', '0:a?', '-map', '0:s?']));
    expect(
      arguments,
      containsAllInOrder(['-c:a:0', 'copy', '-metadata:s:a:0', 'language=eng']),
    );
    expect(arguments, containsAllInOrder(['-c:a:1', 'aac']));
    policy.verify(probe(subtitle: 'mov_text'));
    expect(
      () => policy.verify(probe(subtitle: 'mov_text', secondAudio: false)),
      throwsA(isA<AppFailure>()),
    );
  });
  test('HDR copy refuses bit depth or transfer metadata loss', () {
    final policy = DownloadMediaPolicy(
      probe(codec: 'hevc', pixel: 'yuv420p10le', transfer: 'smpte2084'),
    );
    expect(policy.copyVideo, isTrue);
    expect(
      () => policy.verify(
        probe(codec: 'hevc', transfer: 'smpte2084', subtitle: 'mov_text'),
      ),
      throwsA(isA<AppFailure>()),
    );
    expect(
      () => DownloadMediaPolicy(
        probe(codec: 'prores', pixel: 'yuv422p10le', transfer: 'smpte2084'),
      ),
      throwsA(isA<AppFailure>()),
    );
  });
  test('unsupported image subtitles cannot be silently omitted', () {
    expect(
      () => DownloadMediaPolicy(probe(subtitle: 'hdmv_pgs_subtitle')),
      throwsA(isA<AppFailure>()),
    );
  });
}
