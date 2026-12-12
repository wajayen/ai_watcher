import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/download_media_policy.dart';
import 'package:watcher/media_pipeline.dart';

import 'media_library_test.dart' show fixtureProbe, ProcessMediaExecutor;

void main() {
  MediaProbe metadata(
    Map<String, dynamic> fields, {
    List<Map<String, dynamic>> attachments = const [],
  }) {
    final base = fixtureProbe();
    return MediaProbe({
      ...base.raw,
      'streams': [
        {...base.video, ...fields},
        base.audio,
        ...attachments,
      ],
    });
  }

  test(
    '16 and 32 bit video and BT2020 are protected from lossy normalization',
    () {
      for (final pixel in ['gray16le', 'gbrpf32le', 'rgb48le']) {
        final source = metadata({'pix_fmt': pixel, 'bits_per_raw_sample': '8'});
        expect(source.bitDepth, greaterThan(8));
        expect(source.protectedVideo, isTrue);
        expect(
          () => MergePlan.create([source, metadata({})]),
          throwsA(anything),
        );
      }
      final wide = metadata({
        'color_primaries': 'bt2020',
        'color_space': 'bt2020nc',
      });
      expect(wide.protectedVideo, isTrue);
      expect(() => MergePlan.create([wide, metadata({})]), throwsA(anything));
    },
  );
  final sideData = {
    'side_data_type': 'Mastering display metadata',
    'red_x': '34000/50000',
    'red_y': '16000/50000',
    'max_luminance': '10000000/10000',
  };
  test(
    'HDR signatures are stable across JSON key order and detect metadata loss',
    () {
      final source = metadata({
        'side_data_list': [sideData],
        'color_space': 'bt2020nc',
        'color_range': 'tv',
      });
      final reordered = metadata({
        'color_range': 'tv',
        'color_space': 'bt2020nc',
        'side_data_list': [
          {
            for (final entry in sideData.entries.toList().reversed)
              entry.key: entry.value,
          },
        ],
      });
      expect(source.protectedVideo, isTrue);
      expect(source.videoSignature, reordered.videoSignature);
      expect(() => MergePlan.create([source, metadata({})]), throwsA(anything));
      expect(
        () => DownloadMediaPolicy(source).verify(metadata({})),
        throwsA(anything),
      );
    },
  );
  test(
    'color space range and chroma differences cannot disappear from signatures',
    () {
      final first = metadata({
        'color_space': 'bt709',
        'color_range': 'tv',
        'chroma_location': 'left',
      });
      for (final change in [
        {'color_space': 'bt2020nc'},
        {'color_range': 'pc'},
        {'chroma_location': 'center'},
      ]) {
        final second = metadata({
          'color_space': 'bt709',
          'color_range': 'tv',
          'chroma_location': 'left',
          ...change,
        });
        expect(second.videoSignature, isNot(first.videoSignature));
      }
    },
  );
  test(
    'font attachment content mismatches and MP4 conversion preserve originals',
    () {
      Map<String, dynamic> font(String hash) => {
        'codec_type': 'attachment',
        'codec_name': 'ttf',
        'extradata_hash': hash,
        'tags': {
          'filename': 'font.ttf',
          'mimetype': 'application/x-truetype-font',
        },
      };
      final first = metadata({}, attachments: [font('SHA256:first')]);
      final second = metadata({}, attachments: [font('SHA256:second')]);
      expect(() => MergePlan.create([first, second]), throwsA(anything));
      expect(() => DownloadMediaPolicy(first), throwsA(anything));
      expect(MergePlan.create([first, first]).transportStream, isFalse);
    },
  );
  test(
    'real MKV normalization and concat retain font attachment bytes',
    () async {
      final fonts = [
        File('C:/Windows/Fonts/arial.ttf'),
        File('/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf'),
        File('/System/Library/Fonts/Supplemental/Arial.ttf'),
      ];
      File? font;
      for (final candidate in fonts) {
        if (await candidate.exists()) {
          font = candidate;
          break;
        }
      }
      expect(
        font,
        isNotNull,
        reason:
            'A system font is required for the attachment preservation regression',
      );
      final directory = await Directory.systemTemp.createTemp('watcher-font-');
      final executor = ProcessMediaExecutor();
      try {
        final input = '${directory.path}/source.mkv';
        await executor.run([
          '-f',
          'lavfi',
          '-i',
          'color=s=160x90:r=25:d=1',
          '-c:v',
          'libx264',
          '-attach',
          font!.path,
          '-metadata:s:t:0',
          'mimetype=application/x-truetype-font',
          '-metadata:s:t:0',
          'filename=synthetic-test.ttf',
          input,
        ]);
        final source = await executor.probe(input);
        expect(source.attachments, hasLength(1));
        final plan = MergePlan.create([source, source]);
        final normalized = <String>[];
        for (var i = 0; i < 2; i++) {
          final part = '${directory.path}/part-$i.mkv';
          await executor.run(plan.normalizeArguments(input, part, source, i));
          expect(
            (await executor.probe(part)).attachmentSignature,
            source.attachmentSignature,
          );
          normalized.add(part);
        }
        final list = File('${directory.path}/concat.txt');
        await list.writeAsString(
          normalized.map((file) => "file '$file'").join('\n'),
        );
        final output = '${directory.path}/full.mkv';
        await executor.run([
          '-f',
          'concat',
          '-safe',
          '0',
          '-i',
          list.path,
          '-map',
          '0:V:0',
          '-map',
          '0:t?',
          '-c',
          'copy',
          output,
        ]);
        final result = await executor.probe(output);
        expect(result.attachmentSignature, source.attachmentSignature);
        expect(result.duration, closeTo(2, .2));
      } finally {
        await executor.cancel();
        await directory.delete(recursive: true);
      }
    },
  );
}
