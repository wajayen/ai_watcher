import 'package:watcher/app_shutdown.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'local_persistence_test.dart' show FailingPreferences;
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';
import 'player_tracks_test.dart' show TrackPlayer;

void main() {
  Future<void> settleOperations(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> mount(
    WidgetTester tester,
    RouteRepository repository,
    ScriptedPlayer platform,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    final detail = await repository.detail(FixtureRepository.free);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PlayerScreen(
          detail: detail,
          initialIndex: 0,
          initialPosition: 7,
          repository: repository,
          store: store,
          playerFactory: () => Player(platformPlayer: platform),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    await settleOperations(tester);
  }

  Future<void> unmount(WidgetTester tester, ScriptedPlayer player) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await settleOperations(tester);
    expect(player.disposed, isTrue);
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'completion near the end advances to the next episode',
    (tester) async {
      final repository = RouteRepository();
      final player = ScriptedPlayer();
      await mount(tester, repository, player);
      player.finishEpisode();
      await tester.pump();
      await settleOperations(tester);
      expect(repository.requestedEpisodes.last, 2);
      expect(player.opened.last.uri.toString(), contains('working-route-2'));
    },
  );

  testWidgets(
    'failed final progress save still disposes and retries captured position',
    (tester) async {
      final preferences = FailingPreferences({});
      SharedPreferences.resetStatic();
      SharedPreferencesStorePlatform.instance = preferences;
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      final repository = RouteRepository();
      final player = ScriptedPlayer();
      final detail = await repository.detail(FixtureRepository.free);
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerScreen(
            detail: detail,
            initialIndex: 0,
            initialPosition: 7,
            repository: repository,
            store: store,
            playerFactory: () => Player(platformPlayer: player),
            videoBuilder: (controls) => controls,
          ),
        ),
      );
      await settleOperations(tester);
      await player.seek(const Duration(seconds: 42));
      await tester.pump();
      preferences.failure = 'throw';
      await tester.pumpWidget(const SizedBox.shrink());
      await settleOperations(tester);
      expect(player.disposed, isTrue);
      preferences.failure = '';
      await ShutdownCoordinator.current.settle();
      await settleOperations(tester);
      expect(store.history.first.position, 42);
      expect(tester.takeException(), isNull);
      SharedPreferences.setMockInitialValues({});
    },
  );

  testWidgets(
    'duplicate errors switch once while keeping progress, rate and pause state',
    (tester) async {
      final repository = RouteRepository();
      final player = TrackPlayer();
      player.state = player.state.copyWith(
        tracks: const Tracks(
          audio: [
            AudioTrack('1', '中文音軌', 'zh'),
            AudioTrack('2', 'English', 'en'),
          ],
          subtitle: [SubtitleTrack('1', '繁體中文', 'zh')],
        ),
      );
      await mount(tester, repository, player);
      await tester.tap(find.byKey(const ValueKey('player-settings')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5x').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('音軌與字幕'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('audio-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('subtitle-0')));
      await tester.pump();
      await tester.tap(find.text('返回播放設定'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('關閉選單'));
      await tester.pumpAndSettle();
      await player.seek(const Duration(seconds: 28));
      await tester.pump();
      await tester.tap(find.byTooltip('暂停').first);
      await settleOperations(tester);
      player.fail();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settleOperations(tester);
      expect(repository.fallbackCalls, 1);
      expect(repository.primaryCalls, 1);
      expect(player.opened.last.start, const Duration(seconds: 28));
      expect(player.state.rate, 1.5);
      expect(player.played.last, isFalse);
      expect(player.selectedAudio.last.id, '1');
      expect(player.selectedSubtitles.last.id, '1');
      expect(repository.active.length, 1);
      expect(find.text('暫時無法播放'), findsNothing);
      await unmount(tester, player);
      expect(repository.active, isEmpty);
    },
  );

  testWidgets(
    'recovery exhaustion releases sessions and manual retry keeps the saved position',
    (tester) async {
      final repository = RouteRepository()..broken = true;
      final player = ScriptedPlayer();
      await mount(tester, repository, player);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
        await settleOperations(tester);
      }
      expect(repository.primaryCalls, 2);
      expect(repository.fallbackCalls, 2);
      expect(find.text('暫時無法播放'), findsOneWidget);
      expect(repository.active, isEmpty);
      await tester.pump(const Duration(seconds: 25));
      expect(repository.primaryCalls + repository.fallbackCalls, 4);
      repository.broken = false;
      await tester.tap(find.text('重試播放'));
      await settleOperations(tester);
      expect(player.opened.last.start, const Duration(seconds: 7));
      expect(find.text('暫時無法播放'), findsNothing);
      await unmount(tester, player);
      expect(repository.active, isEmpty);
    },
  );

  testWidgets(
    'switching episodes ignores a delayed fallback and frees both old plans',
    (tester) async {
      final repository = RouteRepository()..deferFallback = true;
      final player = ScriptedPlayer();
      await mount(tester, repository, player);
      player.fail();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await settleOperations(tester);
      expect(repository.pending, isNotNull);
      await tester.tap(find.byKey(const ValueKey('play-episode-2')));
      await settleOperations(tester);
      final currentURL = player.opened.last.uri;
      final late = PlaybackPlan(
        url: 'https://media.test/late.mp4',
        session: 'late',
      );
      repository.active.add(late.session);
      repository.pending!.complete(late);
      await settleOperations(tester);
      expect(player.opened.last.uri, currentURL);
      expect(repository.active.length, 1);
      expect(repository.active, isNot(contains('late')));
      await unmount(tester, player);
      expect(repository.active, isEmpty);
    },
  );
}
