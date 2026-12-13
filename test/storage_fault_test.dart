import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:watcher/local_database.dart';

void main() {
  test(
    'SQLITE_FULL preserves the original error, transaction and retry',
    () async {
      final root = await Directory.systemTemp.createTemp('watcher-full-');
      final path = '${root.path}/local.sqlite';
      final native = sqlite3.open(path);
      final database = LocalDatabase.openWithDatabaseForTesting(native);
      try {
        await database.commit({'stable': 'original'});
        final pages =
            native.select('PRAGMA page_count').single.values.single as int;
        native.execute('PRAGMA max_page_count = ${pages + 1}');
        await expectLater(
          database.commit({'large': 'x' * (1024 * 1024)}),
          throwsA(
            isA<SqliteException>().having(
              (error) => error.resultCode,
              'SQLite result code',
              13,
            ),
          ),
        );
        expect(await database.readValues(), {'stable': 'original'});
        expect(native.autocommit, isTrue);
        native.execute('PRAGMA max_page_count = 10000');
        await database.commit({'stable': 'retry saved'});
        await database.close();
        final restarted = LocalDatabase.openAt(path);
        try {
          expect(await restarted.readValues(), {'stable': 'retry saved'});
        } finally {
          await restarted.close();
        }
      } finally {
        await database.close();
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'newer database schema is rejected without rewriting its version or bytes',
    () async {
      final root = await Directory.systemTemp.createTemp('watcher-newer-db-');
      final file = File('${root.path}/future.sqlite');
      try {
        final native = sqlite3.open(file.path);
        native.execute('CREATE TABLE future_data(value TEXT)');
        native.execute("INSERT INTO future_data VALUES ('preserved')");
        native.execute('PRAGMA user_version = 99');
        native.close();
        final before = await file.readAsBytes();
        expect(() => LocalDatabase.openAt(file.path), throwsStateError);
        expect(await file.readAsBytes(), before);
        final reopened = sqlite3.open(file.path);
        expect(reopened.select('PRAGMA user_version').single.values.single, 99);
        expect(
          reopened.select('SELECT value FROM future_data').single['value'],
          'preserved',
        );
        reopened.close();
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'corrupt database is rejected while preserving the original file',
    () async {
      final root = await Directory.systemTemp.createTemp('watcher-corrupt-db-');
      final file = File('${root.path}/corrupt.sqlite');
      try {
        await file.writeAsString('synthetic corrupted SQLite contents');
        final before = await file.readAsBytes();
        expect(() => LocalDatabase.openAt(file.path), throwsA(anything));
        expect(await file.readAsBytes(), before);
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'terminated writer leaves committed values recoverable after restart',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-crashed-writer-',
      );
      final path = '${root.path}/local.sqlite';
      Process? writer;
      try {
        final database = LocalDatabase.openAt(path);
        await database.commit({'stable': 'committed'});
        await database.close();
        final interpreter = await Process.run(
          Platform.isWindows ? 'py' : 'python3',
          [
            if (Platform.isWindows) '-3',
            '-c',
            'import sys; print(sys.executable)',
          ],
        );
        expect(interpreter.exitCode, 0);
        writer = await Process.start((interpreter.stdout as String).trim(), [
          '-u',
          '-c',
          'import sqlite3,sys,os\ndb=sqlite3.connect(sys.argv[1])\ndb.execute("BEGIN IMMEDIATE")\ndb.execute("INSERT INTO local_values VALUES (?, ?, ?)", ("uncommitted",0,"lost"))\nprint("ready:"+str(os.getpid()),flush=True)\nsys.stdin.read()',
          path,
        ]);
        final errors = writer.stderr.transform(utf8.decoder).join();
        expect(
          await writer.stdout
              .transform(utf8.decoder)
              .transform(const LineSplitter())
              .first
              .timeout(const Duration(seconds: 15)),
          'ready:${writer.pid}',
        );
        writer.kill();
        await writer.exitCode.timeout(const Duration(seconds: 10));
        await errors;
        final recovered = LocalDatabase.openAt(path);
        try {
          expect(await recovered.readValues(), {'stable': 'committed'});
          await recovered.commit({'stable': 'saved after recovery'});
        } finally {
          await recovered.close();
        }
      } finally {
        writer?.kill();
        if (writer != null) await writer.exitCode;
        await root.delete(recursive: true);
      }
    },
  );
}
