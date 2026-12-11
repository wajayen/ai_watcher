import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/media_pipeline.dart';
import 'media_library_test.dart' show ProcessMediaExecutor, fixtureProbe;

void main() {
  test('incompatible track sets and HDR conversion keep originals', () {
    final first = fixtureProbe();
    final multiple = MediaProbe({
      ...first.raw,
      'streams': [
        ...first.streams,
        {
          ...first.audio,
          'tags': {'language': 'jpn'},
        },
      ],
    });
    expect(() => MergePlan.create([first, multiple]), throwsA(anything));
    final hdr = MediaProbe({
      ...first.raw,
      'streams': [
        {...first.video, 'color_transfer': 'smpte2084', 'width': 640},
        first.audio,
      ],
    });
    expect(() => MergePlan.create([first, hdr]), throwsA(anything));
  });
  test(
    'real concat preserves two audio languages and embedded subtitles',
    () async {
      final dir = await Directory.systemTemp.createTemp('watcher-tracks-');
      final executor = ProcessMediaExecutor();
      try {
        final subtitle = File('${dir.path}/subtitle.srt');
        await subtitle.writeAsString(
          '1\n00:00:00,000 --> 00:00:01,000\nSynthetic subtitle\n',
        );
        final inputs = <String>[];
        for (var i = 0; i < 2; i++) {
          final input = '${dir.path}/input-$i.mkv';
          await executor.run([
            '-f',
            'lavfi',
            '-i',
            'color=s=160x90:r=25:d=2',
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=440:duration=2',
            '-f',
            'lavfi',
            '-i',
            'sine=frequency=880:duration=2',
            '-i',
            subtitle.path,
            '-map',
            '0:v',
            '-map',
            '1:a',
            '-map',
            '2:a',
            '-map',
            '3:s',
            '-c:v',
            'libx264',
            '-c:a',
            'aac',
            '-c:s',
            'srt',
            '-metadata:s:a:0',
            'language=eng',
            '-metadata:s:a:1',
            'language=jpn',
            '-metadata:s:s:0',
            'language=zho',
            input,
          ]);
          inputs.add(input);
        }
        final probes = await Future.wait(inputs.map(executor.probe));
        final plan = MergePlan.create(probes);
        expect(plan.transportStream, isFalse);
        final parts = <String>[];
        for (var i = 0; i < inputs.length; i++) {
          final output = '${dir.path}/part-$i.mkv';
          await executor.run(
            plan.normalizeArguments(inputs[i], output, probes[i], i),
          );
          parts.add(output);
        }
        final list = File('${dir.path}/concat.txt');
        await list.writeAsString(parts.map((p) => "file '$p'").join('\n'));
        final output = '${dir.path}/full.mkv';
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
          '0:a?',
          '-map',
          '0:s?',
          '-c',
          'copy',
          output,
        ]);
        final result = await executor.probe(output);
        expect(result.trackSignature, probes.first.trackSignature);
        expect(result.audioTracks, hasLength(2));
        expect(result.subtitles, hasLength(1));
        expect(result.duration, closeTo(4, .3));
        await executor.run([
          '-i',
          output,
          '-map',
          '0:v',
          '-map',
          '0:a',
          '-f',
          'null',
          '-',
        ]);
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
