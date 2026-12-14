import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_request_registry.dart';
import 'package:watcher/local_backup_codec.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/playback_track_preferences.dart';
import 'fixtures.dart';
import 'player_tracks_test.dart' show TrackPlayer;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'request registry isolates cancellation scopes and removes settled IDs',
    () async {
      final cancelled = <String>[];
      final registry = LanRequestRegistry((id) async {
        cancelled.add(id);
      });
      final sync = Completer<int>(), play = Completer<int>();
      final group = <String>{};
      final a = registry.track('sync', () => sync.future, owner: 'sync');
      final b = registry.track(
        'play',
        () => play.future,
        owner: 'play',
        group: group,
      );
      expect(registry.activeCount, 2);
      await registry.cancel(owner: 'sync');
      await registry.cancel(owner: 'sync');
      expect(cancelled, ['sync']);
      await registry.cancel(group: group);
      expect(cancelled, ['sync', 'play']);
      sync.complete(1);
      play.complete(2);
      expect(await a, 1);
      expect(await b, 2);
      expect(registry.activeCount, 0);
      expect(group, isEmpty);
    },
  );
  test(
    'failed native cancellation may retry; operation errors clean registry',
    () async {
      var attempts = 0;
      final registry = LanRequestRegistry((id) async {
        if (++attempts == 1) throw StateError('transient');
      });
      final done = Completer<int>();
      final work = registry.track('retry', () => done.future);
      await registry.cancel();
      await registry.cancel();
      expect(attempts, 2);
      done.complete(1);
      await work;
      await expectLater(
        registry.track<int>(
          'error',
          () async => throw StateError('request failed'),
        ),
        throwsStateError,
      );
      expect(registry.activeCount, 0);
    },
  );
  test(
    'backup codec independently validates exported snapshot and profile boundaries',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      try {
        final content = await store.exportBackup();
        expect(LocalBackupCodec.decode(content)['app'], 'zhenguojian');
        final data = jsonDecode(content) as Map<String, dynamic>;
        data['themeMode'] = 'invalid';
        expect(
          () => LocalBackupCodec.decode(jsonEncode(data)),
          throwsFormatException,
        );
        final profiles = data['profiles'] as List;
        expect(
          () => LocalBackupCodec.readProfiles([...profiles, ...profiles]),
          throwsFormatException,
        );
        expect(
          () => LocalBackupCodec.readFollowSync({
            'favorites': [
              {'id': 'missing'},
            ],
            'followSync': [],
          }),
          throwsFormatException,
        );
      } finally {
        store.dispose();
      }
    },
  );
  test(
    'track service binds captured external subtitles across retry but separates episodes',
    () async {
      final platform = TrackPlayer();
      final player = Player(platformPlayer: platform);
      final tracks = PlaybackTrackPreferences();
      final first = Episode({'id': 'one', 'currentEpisode': 1}, 1),
          next = Episode({'id': 'two', 'currentEpisode': 2}, 2);
      try {
        tracks.capture(
          player,
          PlaybackPlan(url: 'fixture.mp4', session: 'old'),
          FixtureRepository.free,
          first,
          subtitle: SubtitleTrack.data(
            'WEBVTT\n\n00:00.000 --> 00:01.000\nCaption\n',
          ),
        );
        final retry = PlaybackPlan(url: 'retry.mp4', session: 'new');
        expect(
          tracks.forPlan(retry, FixtureRepository.free, first).externalSubtitle,
          contains('Caption'),
        );
        expect(
          tracks.forPlan(retry, FixtureRepository.free, next).externalSubtitle,
          isNull,
        );
        expect(tracks.importBudget.available, isTrue);
      } finally {
        await player.dispose();
      }
    },
  );
}
