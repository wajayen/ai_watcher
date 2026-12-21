import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:watcher/local_database.dart';
import 'package:watcher/local_snapshot.dart';
import 'package:watcher/background_downloads.dart';
import 'package:watcher/local_profiles.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/playback_preferences.dart';
import 'package:watcher/profiles_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart';

class FailingPreferences extends InMemorySharedPreferencesStore {
  FailingPreferences(super.data) : super.withData();
  String failure = '';
  int snapshots = 0;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == 'flutter.localSnapshot.manifest.v2') {
      snapshots++;
      if (failure == 'false') return false;
      if (failure == 'throw') throw StateError('synthetic write failure');
      if (failure == 'after') {
        failure = '';
        await super.setValue(valueType, key, value);
        throw StateError('synthetic acknowledgement failure');
      }
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  test('snapshot generations advance even after a clock rollback', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    const manifest = 'localSnapshot.manifest.v2';
    const prefix = 'localSnapshot.data.v2.';
    final stamp = DateTime.utc(2100).microsecondsSinceEpoch;
    final old = stamp.toRadixString(36);
    await prefs.setString(
      manifest,
      jsonEncode({'version': 2, 'generation': old, 'chunks': 1}),
    );
    await prefs.setString(
      '$prefix$old.0',
      jsonEncode({
        'version': 1,
        'values': {'profiles': '[]'},
      }),
    );
    final snapshot = LocalSnapshot(prefs);
    await snapshot.commit({...snapshot.values, 'themeMode': 'dark'});
    final next = jsonDecode(prefs.getString(manifest)!)['generation'] as String;
    expect(int.parse(next, radix: 36), greaterThan(stamp));
    expect(prefs.getString('$prefix$old.0'), isNull);
    expect(LocalSnapshot(prefs).values['themeMode'], 'dark');
  });
  test(
    'two background connections merge different watched films in one profile',
    () async {
      final directory = await Directory.systemTemp.createTemp('watcher-watch-');
      final first = await LocalDatabase.openInBackground(
        '${directory.path}/watch.sqlite',
      );
      final second = await LocalDatabase.openInBackground(
        '${directory.path}/watch.sqlite',
      );
      String history(String id) => jsonEncode([
        WatchEntry(
          drama: Drama(id: id, source: 'hongguo', title: 'Synthetic'),
          episode: 1,
          position: 12,
          duration: 100,
          updatedAt: DateTime.utc(2025),
        ).toJson(),
      ]);
      try {
        await first.commit({'history': '[]'});
        final before = await first.readValues();
        await first.commit({
          'history': history('hongguo:1'),
        }, previousValues: before);
        await second.commit({
          'history': history('hongguo:2'),
        }, previousValues: before);
        final saved =
            jsonDecode((await first.readValues())['history'] as String) as List;
        expect(saved.map((row) => row['drama']['id']).toSet(), {
          'hongguo:1',
          'hongguo:2',
        });
        final baseline = await first.readValues();
        await first.commit({
          'history': history('hongguo:2'),
        }, previousValues: baseline);
        expect(
          jsonDecode((await second.readValues())['history'] as String),
          hasLength(1),
        );
      } finally {
        await first.close();
        await second.close();
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'background database serializes requests and closes its worker',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'watcher-background-',
      );
      final database = await LocalDatabase.openInBackground(
        '${directory.path}/background.sqlite',
      );
      try {
        await database.commit({'themeMode': 'dark'});
        expect(await database.readValues(), {'themeMode': 'dark'});
        await database.commit(
          {'themeMode': 'light'},
          previousValues: {'themeMode': 'dark'},
        );
        expect(await database.readValues(), {'themeMode': 'light'});
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
      await expectLater(database.readValues(), throwsStateError);
    },
  );
  test(
    'independent database snapshots preserve unrelated writes and replacement removes them',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'watcher-concurrent-',
      );
      final first = LocalDatabase.openAt('${directory.path}/shared.sqlite');
      final second = LocalDatabase.openAt('${directory.path}/shared.sqlite');
      try {
        await first.commit({'themeMode': 'system', 'displayMode': 'auto'});
        final baseline = await first.readValues();
        await first.commit({
          'themeMode': 'dark',
          'displayMode': 'auto',
        }, previousValues: baseline);
        await second.commit({
          'themeMode': 'system',
          'displayMode': 'phone',
        }, previousValues: baseline);
        expect(await first.readValues(), {
          'themeMode': 'dark',
          'displayMode': 'phone',
        });
        await second.commit({'themeMode': 'light'}, replace: true);
        expect(await first.readValues(), {'themeMode': 'light'});
      } finally {
        await first.close();
        await second.close();
        await directory.delete(recursive: true);
      }
    },
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  const drama = Drama(id: 'hongguo:1', source: 'hongguo', title: '舊資料');
  const next = Drama(id: 'hongguo:2', source: 'hongguo', title: '新資料');

  test(
    'closing during database initialization closes the late connection',
    () async {
      SharedPreferences.setMockInitialValues({});
      final opened = Completer<LocalDatabase>();
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
        openDatabase: () => opened.future,
      );
      store.dispose();
      final directory = await Directory.systemTemp.createTemp('watcher-close-');
      try {
        final database = LocalDatabase.openAt('${directory.path}/late.sqlite');
        opened.complete(database);
        await store.ready;
        await expectLater(database.readValues(), throwsStateError);
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );

  Future<(LocalStore, FailingPreferences)> create([
    Map<String, Object> initial = const {},
  ]) async {
    SharedPreferences.resetStatic();
    final platform = FailingPreferences({
      for (final entry in initial.entries) 'flutter.${entry.key}': entry.value,
    });
    SharedPreferencesStorePlatform.instance = platform;
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    await store.ready;
    return (store, platform);
  }

  Future<LocalStore> restart(FailingPreferences platform) async {
    SharedPreferences.resetStatic();
    SharedPreferencesStorePlatform.instance = platform;
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    await store.ready;
    return store;
  }

  test(
    'SQLite migration and failed transaction preserve records after reopening',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'watcher-persistence-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}${Platform.pathSeparator}watcher.sqlite';
      final (legacy, _) = await create();
      await legacy.toggleFavorite(drama);
      final preferences = legacy.preferences;
      final store = LocalStore.forTesting(
        preferences,
        openDatabase: () async => LocalDatabase.openAt(path),
      );
      addTearDown(store.dispose);
      await store.ready;
      expect(store.configurationError, isNull);
      expect(store.favorites.single.id, drama.id);

      final database = sqlite3.open(path);
      try {
        database.execute("""
        CREATE TRIGGER fail_favorites BEFORE UPDATE ON local_values
        WHEN NEW.key = 'favorites'
        BEGIN SELECT RAISE(ABORT, 'synthetic write failure'); END;
      """);
        await expectLater(
          store.toggleFavorite(next),
          throwsA(isA<SqliteException>()),
        );
      } finally {
        database.close();
      }

      final reopened = LocalStore.forTesting(
        preferences,
        openDatabase: () async => LocalDatabase.openAt(path),
      );
      addTearDown(reopened.dispose);
      await reopened.ready;
      expect(reopened.favorites.single.id, drama.id);
      expect(store.favorites.single.id, drama.id);
    },
  );

  for (final failure in ['false', 'throw', 'after']) {
    test(
      'failed $failure writes keep favorites, preferences and progress after restart',
      () async {
        final (store, platform) = await create({
          'plugin_secret': 'outside-the-backup',
        });
        await store.toggleFavorite(drama);
        await store.saveWatch(
          WatchEntry(
            drama: drama,
            episode: 1,
            position: 15,
            duration: 100,
            updatedAt: DateTime.now(),
          ),
        );
        for (final change in <Future<void> Function()>[
          () => store.toggleFavorite(next),
          () => store.clearHistory(),
          () => store.setThemeMode('light'),
          () => store.setPlaybackPreferences(
            const PlaybackPreferences(
              speed: 2,
              quality: 720,
              autoAdvance: false,
            ),
          ),
        ]) {
          platform.failure = failure;
          await expectLater(change(), throwsStateError);
          expect(store.favorites.map((entry) => entry.id), [drama.id]);
          expect(store.watched(drama.id)?.position, 15);
          expect(store.themeMode, 'system');
          expect(store.playbackPreferences.speed, 1);
          final restored = await restart(platform);
          expect(restored.favorites.single.id, drama.id);
          expect(restored.watched(drama.id)?.position, 15);
          expect(restored.themeMode, 'system');
          expect(
            restored.preferences.getString('plugin_secret'),
            'outside-the-backup',
          );
        }
        platform.failure = '';
        await store.retrySave();
        expect((await restart(platform)).favorites.length, 2);
      },
    );
  }

  test(
    'backup restoration is one snapshot and never mixes old and new data',
    () async {
      final (store, platform) = await create({'plugin_secret': 'preserved'});
      await store.toggleFavorite(drama);
      await store.saveWatch(
        WatchEntry(
          drama: drama,
          episode: 1,
          position: 10,
          duration: 100,
          updatedAt: DateTime.now(),
        ),
      );
      final old = await store.exportBackup();
      final backup = jsonDecode(old) as Map<String, dynamic>;
      backup['themeMode'] = 'light';
      final library = (backup['libraries'] as Map)['default'] as Map;
      library.remove('followSync');
      library['favorites'] = [next.toJson()];
      library['followStates'] = {};
      library['history'] = [
        WatchEntry(
          drama: next,
          episode: 2,
          position: 30,
          duration: 100,
          updatedAt: DateTime.now(),
        ).toJson(),
      ];
      library['playback'] = const PlaybackPreferences(
        speed: 1.5,
        quality: 1080,
        autoAdvance: false,
      ).toJson();
      final content = jsonEncode(backup);
      for (final failure in ['false', 'throw', 'after']) {
        platform.failure = failure;
        await expectLater(store.importBackup(content), throwsStateError);
        expect(await store.exportBackup(), old);
        expect(await (await restart(platform)).exportBackup(), old);
      }
      platform.failure = '';
      final before = platform.snapshots;
      await store.retrySave();
      expect(platform.snapshots - before, 1);
      final restored = await restart(platform);
      expect(restored.favorites.single.id, next.id);
      expect(restored.history.single.episode, 2);
      expect(restored.themeMode, 'light');
      expect(restored.playbackPreferences.toJson(), library['playback']);
      expect(restored.preferences.getString('plugin_secret'), 'preserved');
      final compatible = jsonDecode(content) as Map<String, dynamic>;
      ((compatible['libraries'] as Map)['default'] as Map).remove('playback');
      await store.importBackup(jsonEncode(compatible));
      expect(
        store.playbackPreferences.toJson(),
        const PlaybackPreferences().toJson(),
      );
    },
  );

  test(
    'queued mutations preserve all successful records and isolate playback preferences',
    () async {
      final (store, platform) = await create();
      await Future.wait([
        store.toggleFavorite(drama),
        store.toggleFavorite(next),
      ]);
      await store.saveProfile(
        id: 'default',
        name: '管理员',
        sources: [],
        download: true,
        pin: 'abcdef12',
      );
      await store.setPlaybackPreferences(
        const PlaybackPreferences(speed: 1.5, quality: 720, autoAdvance: false),
      );
      await store.saveProfile(
        name: '訪客',
        sources: ['hongguo'],
        download: false,
      );
      final visitor = store.profiles.firstWhere((profile) => !profile.admin);
      await store.switchProfile(visitor.id);
      expect(store.playbackPreferences.speed, 1);
      await store.setPlaybackPreferences(const PlaybackPreferences(speed: .75));
      await store.switchProfile('default', pin: 'abcdef12');
      expect(store.playbackPreferences.speed, 1.5);
      final restored = await restart(platform);
      expect(restored.locked, isTrue);
      await restored.switchProfile('default', pin: 'abcdef12');
      expect(restored.favorites.length, 2);
      expect(restored.playbackPreferences.autoAdvance, isFalse);
    },
  );

  for (final records in <Object>[
    'broken-json',
    '[]',
    jsonEncode([
      const LocalProfile(
        id: 'default',
        name: '管理员',
        admin: true,
        salt: '11111111111111111111111111111111',
        pinHash:
            'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      ).toJson(),
      {'id': 'visitor', 'name': 7},
    ]),
    jsonEncode([
      {
        'id': 'default',
        'name': '管理员',
        'admin': true,
        'sources': [],
        'salt': 'bad',
      },
    ]),
  ]) {
    test(
      'damaged profiles remain locked without replacing raw data: $records',
      () async {
        final (store, platform) = await create({
          'profiles': records,
          'favorites': jsonEncode([drama.toJson()]),
        });
        expect(store.configurationError, isNotNull);
        expect(store.locked, isTrue);
        expect(store.profile.admin, isFalse);
        expect(store.canDownload, isFalse);
        expect(store.favorites, isEmpty);
        expect(store.sources, isEmpty);
        await expectLater(store.switchProfile('default'), throwsStateError);
        expect(platform.snapshots, 0);
        final restored = await restart(platform);
        expect(restored.configurationError, isNotNull);
        expect(restored.preferences.get('profiles'), records);
        expect(store.exportRecoveryData(), contains('舊資料'));
      },
    );
  }

  test(
    'recovery verifies the password before stopping work and restarts on write failure',
    () async {
      final (original, _) = await create();
      await original.saveProfile(
        id: 'default',
        name: 'Synthetic administrator',
        sources: [],
        download: true,
        pin: 'fixture-pin',
      );
      final backup = await original.exportBackup();
      final (damaged, platform) = await create({'profiles': 'damaged'});
      final lifecycle = <String>[];
      var running = true;
      Future<void> withPause(Future<void> Function() install) =>
          BackgroundDownloads.withRecoveryPause(
            install,
            pauseService: () async {
              lifecycle.add('stop');
              running = false;
              return true;
            },
            restartService: () async {
              lifecycle.add('restart');
              running = true;
            },
          );

      await expectLater(
        damaged.recoverBackup(
          backup,
          pin: 'wrong-pin',
          withRecoveryPause: withPause,
        ),
        throwsStateError,
      );
      expect(lifecycle, isEmpty);
      expect(running, isTrue);
      platform.failure = 'throw';
      await expectLater(
        damaged.recoverBackup(
          backup,
          pin: 'fixture-pin',
          withRecoveryPause: withPause,
        ),
        throwsStateError,
      );
      expect(lifecycle, ['stop', 'restart']);
      expect(running, isTrue);
      expect(damaged.configurationError, isNotNull);
      expect(damaged.preferences.getString('profiles'), 'damaged');
      platform.failure = '';
      lifecycle.clear();
      await damaged.recoverBackup(
        backup,
        pin: 'fixture-pin',
        withRecoveryPause: withPause,
      );
      expect(lifecycle, ['stop']);
      expect(damaged.configurationError, isNull);
    },
  );

  testWidgets(
    'damaged profile screen offers recovery without an unlocked administrator',
    (tester) async {
      final (store, _) = await create({'profiles': 'bad'});
      await tester.pumpWidget(
        MaterialApp(home: ProfilesScreen(store: store, locked: true)),
      );
      expect(find.text('從備份還原'), findsOneWidget);
      expect(find.text('重新讀取設定'), findsOneWidget);
      expect(find.text('匯出原始設定'), findsOneWidget);
      expect(find.text('新增使用者'), findsNothing);
      expect(find.text('管理员 · 全部权限'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
