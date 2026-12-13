import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:watcher/local_database.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/lan_season_journal.dart';
import 'package:watcher/models.dart';

const drama = Drama(
  id: 'hongguo:journal',
  source: 'hongguo',
  title: 'Synthetic journal',
);
const scope =
    'lan-season-v1:["default","peer","hongguo","hongguo:journal",false]';
void main() {
  test(
    'journal rows survive isolate restart and checkpoints delete one entry only',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'watcher-journal-',
      );
      final file = '${directory.path}/local.sqlite';
      var database = await LocalDatabase.openInBackground(file);
      try {
        await database.transferJournal({
          'operation': 'replace',
          'scope': scope,
          'entries': {'a': 'one', 'b': 'two'},
        });
        await database.transferJournal({
          'operation': 'complete',
          'scope': scope,
          'entry': 'a',
        });
        expect(await database.readValues(), isEmpty);
        await database.close();
        database = await LocalDatabase.openInBackground(file);
        expect(
          await database.transferJournal({'operation': 'read', 'scope': scope}),
          {'b': 'two'},
        );
        await expectLater(
          database.transferJournal({
            'operation': 'replace',
            'scope': scope,
            'entries': {'bad': 'x' * 65537},
          }),
          throwsStateError,
        );
        expect(
          await database.transferJournal({'operation': 'read', 'scope': scope}),
          {'b': 'two'},
        );
        await database.transferJournal({
          'operation': 'profileClear',
          'profile': 'different',
        });
        expect(
          await database.transferJournal({'operation': 'read', 'scope': scope}),
          isNotEmpty,
        );
        await database.transferJournal({
          'operation': 'profileClear',
          'profile': 'default',
        });
        expect(
          await database.transferJournal({'operation': 'read', 'scope': scope}),
          isEmpty,
        );
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'valid legacy entries migrate once and per-entry completion persists',
    () async {
      final job = {
        'id': 'legacy',
        'drama': drama.toJson(),
        'chapter': {'id': 'a'},
        'index': 1,
        'state': 'completed',
      };
      SharedPreferences.setMockInitialValues({
        scope: jsonEncode({
          'version': 1,
          'jobs': [job],
        }),
      });
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      try {
        final journal = LanSeasonJournal(store, scope);
        expect((await journal.restore(drama)).single.id, 'legacy');
        expect(store.preferences.containsKey(scope), isFalse);
        await journal.complete('legacy');
        expect(await LanSeasonJournal(store, scope).restore(drama), isEmpty);
      } finally {
        store.dispose();
      }
    },
  );
  for (final corrupt in ['{broken', true]) {
    test(
      'legacy corrupt journal is isolated and no longer blocks the next attempt: $corrupt',
      () async {
        SharedPreferences.setMockInitialValues({scope: corrupt});
        final store = LocalStore.forTesting(
          await SharedPreferences.getInstance(),
        );
        try {
          final journal = LanSeasonJournal(store, scope);
          expect(await journal.restore(drama), isEmpty);
          expect(journal.warning, isNotNull);
          expect(store.preferences.containsKey(scope), isFalse);
          expect(await LanSeasonJournal(store, scope).restore(drama), isEmpty);
        } finally {
          store.dispose();
        }
      },
    );
  }
  test(
    'checksum and schema damage are quarantined without affecting saved preferences',
    () async {
      SharedPreferences.setMockInitialValues({});
      final raw = sqlite3.openInMemory();
      final database = LocalDatabase.openWithDatabaseForTesting(raw);
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
        openDatabase: () async => database,
      );
      try {
        await store.ready;
        await database.transferJournal({
          'operation': 'replace',
          'scope': scope,
          'entries': {'a': '{}', 'b': '{}'},
        });
        raw.execute(
          "UPDATE transfer_entries SET payload = 'broken' WHERE entry = 'a'",
        );
        final journal = LanSeasonJournal(store, scope);
        expect(await journal.restore(drama), isEmpty);
        expect(journal.warning, isNotNull);
        expect(
          raw
              .select('SELECT COUNT(*) AS count FROM transfer_quarantine')
              .single['count'],
          2,
        );
        final backup = jsonDecode(await store.exportBackup()) as Map;
        expect(
          (backup['transferRecovery'] as Map)['policy'],
          'revalidate-on-device',
        );
        expect(await LanSeasonJournal(store, scope).restore(drama), isEmpty);
      } finally {
        store.dispose();
      }
    },
  );
}
