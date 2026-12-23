import 'package:watcher/core_bridge.dart';
import 'package:watcher/detail_screen.dart';
import 'package:watcher/downloads_screen.dart';
import 'package:watcher/home_screen.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/playback_loader.dart';
import 'package:watcher/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';
import 'player_fixtures.dart';
import 'remote_test_helpers.dart';

class DownloadRepository extends FixtureRepository {
  final commands = <String>[];
  List<DownloadJob> jobs = [];
  List<int> selected = [];
  int quality = 0;
  int added = 2;
  int localCalls = 0;
  int onlineCalls = 0;
  int alternateCalls = 0;
  bool missing = false;

  Episode episode(int number) => Episode({
    'id': '$number',
    'currentEpisode': number,
    'vip': number == 3,
  }, number);

  DownloadJob job(int number, String state) => DownloadJob(
    id: '$number',
    drama: FixtureRepository.free,
    episode: episode(number),
    state: state,
    bytes: 1024,
    total: 2048,
    progress: .5,
    actualQuality: 1080,
  );

  @override
  bool get supportsDownloads => true;
  @override
  Future<List<DownloadJob>> downloads() async => List.of(jobs);
  @override
  Future<DramaDetail> detail(Drama drama) async {
    detailCalls++;
    return DramaDetail(drama, [episode(1), episode(2), episode(3)]);
  }

  @override
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    selected = episodes.map((episode) => episode.number).toList();
    this.quality = quality;
    return added;
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    commands.add('$command:$id');
    jobs = [
      for (final entry in jobs)
        if (command != 'remove' || entry.id != id)
          if (entry.id == id && (command == 'pause' || command == 'resume'))
            job(entry.episode.number, command == 'pause' ? 'paused' : 'queued')
          else
            entry,
    ];
  }

  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async {
    localCalls++;
    return missing
        ? null
        : const PlaybackPlan(url: '/synthetic/local.mp4', local: true);
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    final plan = await localPlayback(drama, episode);
    if (plan == null) throw AppFailure('本地檔案缺失', code: 'local_media');
    return plan;
  }

  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    onlineCalls++;
    return const PlaybackPlan(url: 'https://synthetic.test/online.mp4');
  }

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async {
    alternateCalls++;
    throw AppFailure('本地影片不應該自動切線');
  }
}

void main() {
  Future<void> reveal(WidgetTester tester, String id) async {
    final task = find.byKey(ValueKey('download-task-$id'));
    if (task.evaluate().isEmpty) {
      final title = find.text(FixtureRepository.free.title);
      if (title.evaluate().isNotEmpty) {
        await tester.tap(title.first);
        await tester.pumpAndSettle();
      }
    }
    await tester.scrollUntilVisible(
      task,
      150,
      scrollable: find.byType(Scrollable).last,
      maxScrolls: 35,
    );
  }

  Future<void> action(WidgetTester tester, String id, String value) async {
    await reveal(tester, id);
    final menu = find.descendant(
      of: find.byKey(ValueKey('download-task-$id')),
      matching: find.byType(PopupMenuButton<String>),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byWidgetPredicate(
        (w) => w is PopupMenuItem<String> && w.value == value,
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<LocalStore> makeStore() async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    return store;
  }

  void size(WidgetTester tester, Size value) {
    tester.view.physicalSize = value;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> tick(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  test(
    'local-only loader never falls through to online; explicit online bypasses it',
    () async {
      final repository = DownloadRepository()..missing = true;
      final loader = PlaybackLoader(repository);
      await expectLater(
        loader.load(
          FixtureRepository.free,
          repository.episode(1),
          localOnly: true,
        ),
        throwsA(
          isA<AppFailure>().having(
            (error) => error.code,
            'code',
            'local_media',
          ),
        ),
      );
      expect(repository.onlineCalls, 0);
      final plan = await loader.load(
        FixtureRepository.free,
        repository.episode(1),
        localOnly: true,
        online: true,
      );
      expect(plan!.local, isFalse);
      expect(repository.localCalls, 1);
      expect(repository.onlineCalls, 1);
      await loader.close();
    },
  );

  for (final added in [2, 0]) {
    testWidgets(
      'detail download picker handles VIP, quality and added=$added',
      (tester) async {
        size(tester, const Size(390, 844));
        final repository = DownloadRepository()..added = added;
        final store = await makeStore();
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: DetailScreen(
              drama: FixtureRepository.free,
              repository: repository,
              store: store,
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('下載選集'));
        await tester.pumpAndSettle();
        expect(find.text('加入下載 · 2 集'), findsOneWidget);
        expect(find.text('已選 VIP 集可能只能下載試看內容。'), findsNothing);
        await tester.tap(find.text('全選'));
        await tester.pumpAndSettle();
        expect(find.text('已選 VIP 集可能只能下載試看內容。'), findsOneWidget);
        await tester.tap(find.byTooltip('選擇範圍'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('仅非 VIP'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('download-quality')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('720P').last);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('enqueue-downloads')));
        await tester.pumpAndSettle();
        expect(repository.selected, [1, 2]);
        expect(repository.quality, 720);
        expect(
          find.text(added == 0 ? '所選集數已在下載列表中' : '已加入 2 集，已有工作會自動略過'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('queue controls, filtering and deletion work on a narrow phone', (
    tester,
  ) async {
    size(tester, const Size(360, 760));
    final repository = DownloadRepository();
    repository.jobs = [
      repository.job(1, 'downloading'),
      repository.job(2, 'completed'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: DownloadsScreen(repository: repository, store: await makeStore()),
      ),
    );
    await tick(tester);
    await action(tester, '1', 'pause');
    await tick(tester);
    expect(repository.commands, ['pause:1']);
    await action(tester, '1', 'resume');
    await tick(tester);
    expect(repository.commands.last, 'resume:1');
    await tester.tap(find.byTooltip('篩選下載合集'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('已下載'));
    await tester.tap(find.text('套用'));
    await tick(tester);
    expect(find.byKey(const ValueKey('download-task-1')), findsNothing);
    await action(tester, '2', 'remove');
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留'));
    await tester.pumpAndSettle();
    expect(repository.commands, isNot(contains('remove:2')));
    await action(tester, '2', 'remove');
    await tester.pumpAndSettle();
    await tester.tap(find.text('確認刪除'));
    await tester.pumpAndSettle();
    expect(repository.commands.last, 'remove:2');
    expect(find.text('沒有符合條件的工作'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'downloaded episode playback uses saved metadata and progress without detail requests',
    (tester) async {
      final repository = DownloadRepository();
      repository.jobs = [
        repository.job(3, 'completed'),
        repository.job(2, 'paused'),
        repository.job(1, 'completed'),
      ];
      final store = await makeStore();
      await store.saveWatch(
        WatchEntry(
          drama: FixtureRepository.free,
          episode: 3,
          position: 28,
          duration: 100,
          updatedAt: DateTime.now(),
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: DownloadsScreen(
            repository: repository,
            store: store,
            playerBuilder: (detail, index, position) {
              expect(detail.episodes.map((episode) => episode.number), [1, 3]);
              expect(index, 1);
              expect(position, 28);
              return const Scaffold(body: Text('offline player'));
            },
          ),
        ),
      );
      await tick(tester);
      await reveal(tester, '3');
      await tester.tap(find.byKey(const ValueKey('download-task-3')));
      await tester.pumpAndSettle();
      expect(find.text('offline player'), findsOneWidget);
      expect(repository.detailCalls, 0);
      expect(repository.onlineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  for (final localOnly in [true, false]) {
    testWidgets(
      'local failure requires manual online choice, retains progress; localOnly=$localOnly',
      (tester) async {
        size(tester, const Size(800, 720));
        final repository = DownloadRepository();
        final player = ScriptedPlayer();
        final detail = await repository.detail(FixtureRepository.free);
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: PlayerScreen(
              detail: detail,
              initialIndex: 0,
              initialPosition: 7,
              localOnly: localOnly,
              repository: repository,
              store: await makeStore(),
              playerFactory: () => Player(platformPlayer: player),
              videoBuilder: (controls) => controls,
            ),
          ),
        );
        await tick(tester);
        expect(player.opened.single.uri, contains('local.mp4'));
        await player.seek(const Duration(seconds: 28));
        await tester.pump();
        player.fail();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await tick(tester);
        if (localOnly) {
          expect(find.text('重試本機播放'), findsOneWidget);
          await tester.pump(const Duration(seconds: 25));
          expect(repository.onlineCalls, 0);
          expect(repository.alternateCalls, 0);
          expect(repository.localCalls, 1);
          await tester.ensureVisible(find.text('改為線上播放'));
          await tester.tap(find.text('改為線上播放'));
          await tick(tester);
        } else {
          expect(repository.onlineCalls, 1);
          expect(repository.alternateCalls, 0);
          expect(repository.localCalls, 1);
        }
        expect(player.opened.last.uri, contains('online.mp4'));
        expect(player.opened.last.start, const Duration(seconds: 28));
        await tester.tap(find.byTooltip('下一集').last);
        await tick(tester);
        expect(player.opened.last.uri, contains('local.mp4'));
        expect(repository.onlineCalls, 1);
        await tester.pumpWidget(const SizedBox.shrink());
        await tick(tester);
        expect(player.disposed, isTrue);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'missing local media exposes online choice without contacting the source',
    (tester) async {
      final repository = DownloadRepository()..missing = true;
      final player = ScriptedPlayer();
      final detail = await repository.detail(FixtureRepository.free);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: PlayerScreen(
            detail: detail,
            initialIndex: 0,
            repository: repository,
            store: await makeStore(),
            playerFactory: () => Player(platformPlayer: player),
            videoBuilder: (controls) => controls,
          ),
        ),
      );
      await tick(tester);
      expect(find.text('改為線上播放'), findsOneWidget);
      expect(player.opened, isEmpty);
      expect(repository.onlineCalls, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      await tick(tester);
      await tester.pump(const Duration(seconds: 31));
    },
  );

  testWidgets(
    'TV download navigation and long queue remain usable with only the remote',
    (tester) async {
      size(tester, const Size(960, 540));
      final repository = DownloadRepository();
      repository.jobs = List.generate(
        20,
        (index) => repository.job(index + 1, 'paused'),
      );
      await tester.pumpWidget(
        televisionHost(
          child: HomeScreen(repository: repository, store: await makeStore()),
        ),
      );
      await tester.pumpAndSettle();
      focusRemote(tester, find.byKey(const ValueKey('tv-nav-3')));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      await tester.tap(find.text(FixtureRepository.free.title));
      await tester.pumpAndSettle();
      focusRemote(tester, find.byKey(const ValueKey('download-task-1')));
      await tester.pumpAndSettle();
      for (var i = 0; i < 12; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(find.text('測試短劇 · 第 13 集').last, findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tick(tester);
      expect(repository.commands.last, 'resume:13');
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
