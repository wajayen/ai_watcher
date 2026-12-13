import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/cast_tracks.dart';
import 'package:watcher/cast_media_preparer.dart';
import 'package:watcher/media_pipeline.dart';
import 'package:watcher/models.dart';
import 'media_library_test.dart' show ProcessMediaExecutor;

void main() {
  test('invalid probe inputs keep asynchronous error handling', () async {
    final executor = FFmpegExecutor();
    await expectLater(executor.probe(''), throwsA(isA<Exception>()));
    await expectLater(
      executor.probePlayback(
        const PlaybackPlan(url: 'ftp://example.invalid/media'),
      ),
      throwsA(isA<Exception>()),
    );
  });
  TestWidgetsFlutterBinding.ensureInitialized();
  test('content identity includes source drama and stable episode ID', () {
    const a = Drama(id: 'source:a', source: 'hongguo', title: 'same');
    const b = Drama(id: 'source:b', source: 'hongguo', title: 'same');
    final first = Episode({'id': 'a', 'currentEpisode': 1}, 1);
    final second = Episode({'id': 'b', 'currentEpisode': 1}, 1);
    expect(
      castContentIdentity(a, first),
      isNot(castContentIdentity(a, second)),
    );
    expect(castContentIdentity(a, first), isNot(castContentIdentity(b, first)));
  });
  test(
    'route change revalidates selected audio even if the session is unchanged',
    () {
      const choice = CastTrackSelection(
        sourceSession: 'session',
        sourceRouteIndex: 0,
        audio: CastTrackChoice(1, language: 'jpn'),
      );
      final probe = MediaProbe({
        'streams': [
          {
            'codec_type': 'audio',
            'tags': {'language': 'jpn'},
          },
          {
            'codec_type': 'audio',
            'tags': {'language': 'eng'},
          },
        ],
      });
      expect(choice.resolve(probe, 'session', routeIndex: 1).audio, 0);
    },
  );
  test(
    'changed download version resolves selected language despite reordered tracks',
    () {
      const selection = CastTrackSelection(
        sourceSession: 'online',
        audio: CastTrackChoice(1, language: 'jpn'),
      );
      final resolved = selection.resolve(
        MediaProbe({
          'streams': [
            {
              'codec_type': 'audio',
              'tags': {'language': 'ja'},
            },
            {
              'codec_type': 'audio',
              'tags': {'language': 'eng'},
            },
          ],
        }),
        'download',
      );
      expect(resolved.audio, 0);
    },
  );
  test('ambiguous downloaded track does not silently choose the first', () {
    const choice = CastTrackChoice(1, language: 'jpn');
    expect(
      () => choice.resolve([
        {
          'tags': {'language': 'jpn'},
        },
        {
          'tags': {'language': 'jpn'},
        },
      ], false),
      throwsStateError,
    );
  });
  test(
    'image subtitles require selecting another track or switching them off',
    () {
      const selection = CastTrackSelection(
        sourceSession: 'source',
        subtitle: CastTrackChoice(0),
      );
      expect(
        () => selection.resolve(
          MediaProbe({
            'streams': [
              {'codec_type': 'subtitle', 'codec_name': 'hdmv_pgs_subtitle'},
            ],
          }),
          'source',
        ),
        throwsStateError,
      );
    },
  );
  test('external subtitle is never reused on another episode', () {
    const selection = CastTrackSelection(
      sourceSession: 'episode-1',
      contentID: 'episode-1',
      externalSubtitle: 'WEBVTT',
      audio: CastTrackChoice(1, language: 'jpn'),
    );
    expect(
      selection
          .forPlan('retry-session', contentID: 'episode-1')
          .externalSubtitle,
      'WEBVTT',
    );
    final next = selection.forPlan('episode-1', contentID: 'episode-2');
    expect(next.externalSubtitle, isNull);
    expect(next.subtitlesOff, isTrue);
    expect(next.audio?.language, 'jpn');
  });
  test(
    'network track probe preserves headers and restricts input protocols',
    () async {
      List<String>? arguments;
      final executor = FFmpegExecutor(
        probeStarter: (args) async {
          arguments = args;
          return MediaProbeTask(7, Future.value(MediaProbe({'streams': []})));
        },
        cancelSession: (_) async {},
      );
      await executor.probePlayback(
        const PlaybackPlan(
          url: 'https://example.invalid/media',
          headers: {'Referer': 'https://example.invalid/'},
        ),
      );
      expect(arguments, contains('file,http,https,tcp,tls,crypto,data'));
      expect(arguments, contains('Referer: https://example.invalid/\r\n'));
      expect(arguments, contains('-rw_timeout'));
    },
  );
  test(
    'real cast preparation keeps selected audio and embedded or external text subtitles',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-cast-tracks-',
      );
      final executor = ProcessMediaExecutor();
      final subtitle = File('${root.path}/source.srt');
      await subtitle.writeAsString(
        '1\n00:00:01,200 --> 00:00:01,800\nSelected caption\n',
      );
      final source = '${root.path}/source.mkv';
      try {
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
          source,
        ]);
        for (final external in [false, true]) {
          final prepared = await CastMediaPreparer.start(
            plan: PlaybackPlan(
              url: source,
              local: true,
              session: 'source',
              durationMs: 2000,
            ),
            position: const Duration(milliseconds: 500),
            executor: executor,
            temporaryRoot: root,
            tracks: CastTrackSelection(
              sourceSession: 'source',
              audio: const CastTrackChoice(1),
              subtitle: external ? null : const CastTrackChoice(0),
              externalSubtitle: external ? await subtitle.readAsString() : null,
            ),
          );
          try {
            final probe = await executor.probe(
              '${prepared.directory.path}/index.m3u8',
            );
            expect(probe.audioTracks, hasLength(1));
            expect(
              (probe.audioTracks.single['tags'] as Map?)?['language'],
              'jpn',
            );
            final captions = await File(
              '${prepared.directory.path}/selected.vtt',
            ).readAsString();
            expect(captions, startsWith('WEBVTT'));
            expect(captions, contains('Selected caption'));
            final cue = RegExp(
              r'00:00\.(\d{3}) --> 00:01\.(\d{3})',
            ).firstMatch(captions);
            expect(cue, isNotNull);
            expect(int.parse(cue!.group(1)!), closeTo(700, 40));
            expect(int.parse(cue.group(2)!), closeTo(300, 40));
            expect(prepared.selectedSubtitle?.format, 'vtt');
          } finally {
            await prepared.dispose();
          }
        }
      } finally {
        await executor.cancel();
        await root.delete(recursive: true);
      }
    },
  );
}
