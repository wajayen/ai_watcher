import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/follow_state.dart';
import 'package:watcher/local_database.dart';
import 'package:watcher/models.dart';
import 'package:watcher/watch_history.dart';

void main() {
  final drama = Drama(
    id: 'hongguo:synthetic',
    source: 'hongguo',
    title: 'Synthetic',
  );

  test('source capabilities preserve independent search and media flags', () {
    final capabilities = SourceCapabilities.fromJson({
      'search': {'online': true, 'paged': false, 'suggestions': true},
      'categories': true,
      'catalogPaged': false,
      'downloads': false,
      'casting': true,
    });
    expect(capabilities.search.online, isTrue);
    expect(capabilities.search.paged, isFalse);
    expect(capabilities.search.suggestions, isTrue);
    expect(capabilities.categories, isTrue);
    expect(capabilities.catalogPaged, isFalse);
    expect(capabilities.downloads, isFalse);
    expect(capabilities.casting, isTrue);
  });

  test(
    'resume survives renumbering and metadata updates by episode identity',
    () {
      final episodes = [
        Episode({'id': 'new', 'currentEpisode': 1}, 1),
        Episode({'id': 'saved', 'currentEpisode': 2}, 2),
        Episode({'id': 'next', 'currentEpisode': 3}, 3),
      ];
      final entry = WatchEntry(
        drama: drama,
        episode: 1,
        episodeId: 'saved',
        position: 20,
        duration: 60,
        updatedAt: DateTime.utc(2026),
      );
      final restored = WatchEntry.fromJson(entry.toJson());
      expect(resumeEpisodeIndex(episodes, restored), 1);
      expect(restored.matches(episodes[0]), isFalse);
      expect(WatchHistory.withDrama(restored, drama).episodeId, 'saved');
      expect(
        resumeEpisodeIndex(
          episodes,
          WatchEntry(
            drama: drama,
            episode: 1,
            episodeId: 'saved',
            position: 60,
            duration: 60,
            updatedAt: DateTime.utc(2026),
          ),
        ),
        2,
      );
      final legacy = Map<String, dynamic>.from(entry.toJson())
        ..remove('episodeId');
      expect(resumeEpisodeIndex(episodes, WatchEntry.fromJson(legacy)), 0);
    },
  );

  String history(double position, String updatedAt) => jsonEncode([
    {
      'drama': drama.toJson(),
      'episode': 1,
      'episodeId': 'saved',
      'position': position,
      'duration': 100,
      'updatedAt': updatedAt,
    },
  ]);

  Future<void> withConnections(
    Future<void> Function(LocalDatabase, LocalDatabase) run,
  ) async {
    final directory = await Directory.systemTemp.createTemp(
      'watcher-conflict-',
    );
    final first = await LocalDatabase.openInBackground(
      '${directory.path}/history.sqlite',
    );
    final second = await LocalDatabase.openInBackground(
      '${directory.path}/history.sqlite',
    );
    try {
      await run(first, second);
    } finally {
      await first.close();
      await second.close();
      await directory.delete(recursive: true);
    }
  }

  test(
    'late stale progress cannot overwrite a newer same-film update',
    () => withConnections((first, second) async {
      await first.commit({'history': history(1, '2026-01-01T00:00:00Z')});
      final baseline = await first.readValues();
      await first.commit({
        'history': history(80, '2026-01-03T00:00:00Z'),
      }, previousValues: baseline);
      final acknowledged = await second.commit({
        'history': history(20, '2026-01-02T00:00:00Z'),
      }, previousValues: baseline);
      expect(
        (jsonDecode(acknowledged['history'] as String) as List)
            .single['position'],
        80,
      );
      expect(await first.readValues(), acknowledged);
    }),
  );

  test(
    'concurrent delete preserves a newly updated record',
    () => withConnections((first, second) async {
      await first.commit({'history': history(1, '2026-01-01T00:00:00Z')});
      final baseline = await first.readValues();
      await first.commit({
        'history': history(80, '2026-01-03T00:00:00Z'),
      }, previousValues: baseline);
      await second.commit({'history': '[]'}, previousValues: baseline);
      expect(
        (jsonDecode((await first.readValues())['history'] as String) as List)
            .single['position'],
        80,
      );
    }),
  );

  test(
    'a stale writer cannot resurrect a concurrently deleted film',
    () => withConnections((first, second) async {
      await first.commit({'history': history(1, '2026-01-01T00:00:00Z')});
      final baseline = await first.readValues();
      await first.commit({'history': '[]'}, previousValues: baseline);
      await second.commit({
        'history': history(80, '2026-01-03T00:00:00Z'),
      }, previousValues: baseline);
      expect(
        jsonDecode((await first.readValues())['history'] as String),
        isEmpty,
      );
    }),
  );

  test(
    'invalid legacy timestamps do not abort concurrent history commits',
    () => withConnections((first, second) async {
      await first.commit({'history': history(1, 'invalid')});
      final baseline = await first.readValues();
      await first.commit({
        'history': history(20, 'also-invalid'),
      }, previousValues: baseline);
      await second.commit({
        'history': history(80, '2026-01-03T00:00:00Z'),
      }, previousValues: baseline);
      expect(
        (jsonDecode((await first.readValues())['history'] as String) as List)
            .single['position'],
        80,
      );
    }),
  );

  test(
    'equal timestamp conflicts converge regardless of commit order',
    () async {
      String? expected;
      for (final reverse in [false, true]) {
        await withConnections((first, second) async {
          await first.commit({'history': '[]'});
          final baseline = await first.readValues();
          final values = [
            history(20, '2026-01-03T00:00:00Z'),
            history(80, '2026-01-03T00:00:00Z'),
          ];
          await first.commit({
            'history': values[reverse ? 1 : 0],
          }, previousValues: baseline);
          await second.commit({
            'history': values[reverse ? 0 : 1],
          }, previousValues: baseline);
          final actual = (await first.readValues())['history'] as String;
          expected ??= actual;
          expect(actual, expected);
        });
      }
    },
  );
}
