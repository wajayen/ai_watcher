import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';
import 'transfer_journal_store.dart';

class LocalDatabase {
  LocalDatabase._local(this._local) : _commands = null;
  LocalDatabase._remote(this._commands) : _local = null;

  final _SqliteStore? _local;
  SendPort? _commands;
  bool _closed = false;
  Isolate? _isolate;
  ReceivePort? _lifecycle;
  final _failure = Completer<Object?>();
  bool _failed = false;
  Duration _requestTimeout = const Duration(seconds: 30);

  void _fail() {
    if (_failed) return;
    _failed = true;
    _isolate?.kill(priority: Isolate.immediate);
    _failure.completeError(StateError('資料庫工作程序已結束，請重新開啟應用確認儲存結果'));
    _lifecycle?.close();
  }

  static Future<LocalDatabase> open() async {
    final directory = await getApplicationSupportDirectory();
    final pointer = File(p.join(directory.path, 'watcher-local.active.json'));
    var name = 'watcher-local.sqlite';
    if (await pointer.exists()) {
      if (await pointer.length() > 1024) throw const FormatException('資料庫索引無效');
      final data = jsonDecode(await pointer.readAsString()) as Map;
      final candidate = data['file'];
      if (data['schema'] != 1 ||
          candidate is! String ||
          !RegExp(
            r'^watcher-local-recovered-[a-zA-Z0-9_-]+\.sqlite$',
          ).hasMatch(candidate)) {
        throw const FormatException('資料庫索引無效');
      }
      name = candidate;
      if (!await File(p.join(directory.path, name)).exists()) {
        throw StateError('還原資料庫遺失，原始資料已保留');
      }
    }
    return openInBackground(p.join(directory.path, name));
  }

  static Future<LocalDatabase> recover(Map<String, Object> values) async {
    final directory = await getApplicationSupportDirectory();
    final file = await File(
      p.join(
        directory.path,
        'watcher-local-recovered-${DateTime.now().microsecondsSinceEpoch}-$pid.sqlite',
      ),
    ).create(exclusive: true);
    final database = await openInBackground(file.path);
    try {
      await database.commit(values, replace: true);
      if (!mapEquals(await database.readValues(), values)) {
        throw StateError('還原資料核對失敗，未切換資料庫');
      }
      final pointer = File(p.join(directory.path, 'watcher-local.active.json'));
      final pending = File('${file.path}.active');
      await pending.writeAsString(
        jsonEncode({'schema': 1, 'file': p.basename(file.path)}),
        flush: true,
      );
      await pending.rename(pointer.path);
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  static LocalDatabase openAt(String path) =>
      LocalDatabase._local(_SqliteStore.openAt(path));

  @visibleForTesting
  static LocalDatabase openWithDatabaseForTesting(Database database) =>
      LocalDatabase._local(_SqliteStore.initialize(database));

  static Future<LocalDatabase> openInBackground(String path) =>
      _openWithWorker(path, _databaseWorker);

  @visibleForTesting
  static Future<LocalDatabase> openWithWorkerForTesting(
    String path,
    void Function((String, SendPort)) worker, {
    Duration requestTimeout = const Duration(seconds: 30),
  }) => _openWithWorker(path, worker, requestTimeout: requestTimeout);

  static Future<LocalDatabase> _openWithWorker(
    String path,
    void Function((String, SendPort)) worker, {
    Duration requestTimeout = const Duration(seconds: 30),
  }) async {
    final response = ReceivePort();
    final lifecycle = ReceivePort();
    final database = LocalDatabase._remote(null)
      .._requestTimeout = requestTimeout;
    unawaited(database._failure.future.catchError((Object _) => null));
    lifecycle.listen((_) => database._fail());
    database._lifecycle = lifecycle;
    try {
      database._isolate = await Isolate.spawn(
        worker,
        (path, response.sendPort),
        onExit: lifecycle.sendPort,
        onError: lifecycle.sendPort,
        errorsAreFatal: true,
      );
      final result =
          await Future.any([
                response.first,
                database._failure.future,
              ]).timeout(const Duration(seconds: 15))
              as List;
      if (result[0] != true) throw StateError(result[1] as String);
      database._commands = result[1] as SendPort;
      return database;
    } catch (_) {
      database._isolate?.kill(priority: Isolate.immediate);
      lifecycle.close();
      rethrow;
    } finally {
      response.close();
    }
  }

  static LocalDatabase inMemory() =>
      LocalDatabase._local(_SqliteStore.initialize(sqlite3.openInMemory()));

  Future<Map<String, String>> transferJournal(Map<String, Object?> data) async {
    _ensureOpen();
    if (_local case final local?) {
      return TransferJournalStore(local._database).command(data);
    }
    return Map<String, String>.from(
      await _request('transferJournal', data) as Map,
    );
  }

  Future<Map<String, Object>> readValues() async {
    _ensureOpen();
    if (_local case final local?) return local.readValues();
    return Map<String, Object>.from(await _request('read') as Map);
  }

  Future<Map<String, Object>> commit(
    Map<String, Object> values, {
    Map<String, Object>? previousValues,
    bool replace = false,
  }) async {
    _ensureOpen();
    final full = replace || previousValues == null;
    final changed = full
        ? values
        : <String, Object>{
            for (final entry in values.entries)
              if (previousValues[entry.key] != entry.value)
                entry.key: entry.value,
          };
    final before = full
        ? null
        : <String, Object>{
            for (final entry in previousValues.entries)
              if (changed.containsKey(entry.key) ||
                  !values.containsKey(entry.key))
                entry.key: entry.value,
          };
    if (_local case final local?) {
      final result = await local.commit(
        changed,
        previousValues: before,
        replace: full,
      );
      return full
          ? result
          : {
              ...values,
              for (final key in changed.keys)
                if (result.containsKey(key)) key: result[key]!,
            };
    }
    final acknowledged = Map<String, Object>.from(
      await _request('commit', {
            'values': changed,
            'previous': before,
            'replace': full,
          })
          as Map,
    );
    return full ? acknowledged : {...values, ...acknowledged};
  }

  Future<Object?> _request(
    String operation, [
    Map<String, Object?>? data,
  ]) async {
    if (_failed) throw StateError('資料庫工作程序無法使用，請重新開啟應用確認儲存結果');
    final response = ReceivePort();
    try {
      _commands!.send((operation, data, response.sendPort));
      final result =
          await Future.any([response.first, _failure.future]).timeout(
                _requestTimeout,
                onTimeout: () {
                  _fail();
                  throw StateError('資料庫未回應，請重新開啟應用確認儲存結果');
                },
              )
              as List;
      if (result[0] != true) throw StateError(result[1] as String);
      return result[1];
    } finally {
      response.close();
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('本機資料庫已關閉');
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (_local case final local?) {
      local.close();
    } else {
      try {
        if (!_failed) await _request('close');
      } finally {
        _isolate?.kill(priority: Isolate.immediate);
        _lifecycle?.close();
      }
    }
  }
}

@pragma('vm:entry-point')
void _databaseWorker((String, SendPort) input) async {
  final _SqliteStore store;
  try {
    store = _SqliteStore.openAt(input.$1);
  } catch (error) {
    input.$2.send([false, error.toString()]);
    return;
  }
  final commands = ReceivePort();
  input.$2.send([true, commands.sendPort]);
  try {
    await for (final message in commands) {
      final (operation, data, response) =
          message as (String, Map<String, Object?>?, SendPort);
      try {
        if (operation == 'close') {
          store.close();
          response.send([true, null]);
          break;
        }
        if (operation == 'transferJournal') {
          response.send([
            true,
            TransferJournalStore(store._database).command(data!),
          ]);
          continue;
        }
        final result = operation == 'read'
            ? store.readValues()
            : await store.commit(
                Map<String, Object>.from(data!['values'] as Map),
                previousValues: data['previous'] == null
                    ? null
                    : Map<String, Object>.from(data['previous'] as Map),
                replace: data['replace'] == true,
              );
        response.send([
          true,
          operation == 'read' || data?['replace'] == true
              ? result
              : {
                  for (final key in (data!['values'] as Map).keys)
                    if (result.containsKey(key)) key: result[key],
                },
        ]);
      } catch (error) {
        response.send([false, error.toString()]);
      }
    }
  } finally {
    store.close();
    commands.close();
  }
}

class _SqliteStore {
  static Object? canonical(Object? value) {
    if (value is Map) {
      final keys = value.keys.whereType<String>().toList()..sort();
      return {for (final key in keys) key: canonical(value[key])};
    }
    if (value is List) return value.map(canonical).toList();
    return value;
  }

  static String recordKey(Object? value) => jsonEncode(canonical(value));

  static DateTime recordTime(Map row) =>
      DateTime.tryParse(row['updatedAt']?.toString() ?? '') ??
      DateTime.utc(2000);

  static String mergeHistory(String baseline, String incoming, String stored) {
    Map<String, Map<String, dynamic>> records(String raw) {
      final result = <String, Map<String, dynamic>>{};
      final Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        return result;
      }
      if (decoded is! List) return result;
      for (final row in decoded) {
        if (row is! Map || row['drama'] is! Map) continue;
        final id = (row['drama'] as Map)['id'];
        if (id is! String || id.isEmpty) continue;
        final entry = Map<String, dynamic>.from(row);
        final previous = result[id];
        if (previous == null || compareRecords(entry, previous) > 0) {
          result[id] = entry;
        }
      }
      return result;
    }

    final before = records(baseline);
    final desired = records(incoming);
    final current = records(stored);
    for (final id in before.keys) {
      if (!desired.containsKey(id) &&
          recordKey(current[id]) == recordKey(before[id])) {
        current.remove(id);
      }
    }
    for (final entry in desired.entries) {
      if (recordKey(before[entry.key]) == recordKey(entry.value)) continue;
      final existing = current[entry.key];
      if (existing == null && before.containsKey(entry.key)) continue;
      if (existing == null || compareRecords(entry.value, existing) > 0) {
        current[entry.key] = entry.value;
      }
    }
    final sorted = current.values.toList()
      ..sort((a, b) {
        final time = recordTime(b).compareTo(recordTime(a));
        return time != 0
            ? time
            : (a['drama']['id'] as String).compareTo(
                b['drama']['id'] as String,
              );
      });
    return jsonEncode(sorted.take(300).toList());
  }

  static int compareRecords(Map incoming, Map stored) {
    final time = recordTime(incoming).compareTo(recordTime(stored));
    return time != 0 ? time : recordKey(incoming).compareTo(recordKey(stored));
  }

  _SqliteStore._(this._database);

  final Database _database;
  bool _closed = false;

  static _SqliteStore openAt(String path) => initialize(sqlite3.open(path));

  static _SqliteStore initialize(Database database) {
    try {
      final version =
          database.select('PRAGMA user_version').single.values.single as int;
      if (version > 1) {
        throw StateError('資料庫由較新版本建立，請使用新版應用開啟；原始資料已保留');
      }
      final health = database.select('PRAGMA quick_check(1)');
      if (health.length != 1 || health.single.values.single != 'ok') {
        throw StateError('資料庫完整性檢查失敗，請從備份還原；原始資料已保留');
      }
      database.execute('PRAGMA busy_timeout = 5000');
      database.execute('PRAGMA journal_mode = WAL');
      database.execute('''
        CREATE TABLE IF NOT EXISTS local_values (
          key TEXT PRIMARY KEY NOT NULL,
          kind INTEGER NOT NULL,
          value TEXT NOT NULL
        )
      ''');
      database.execute('PRAGMA user_version = 1');
      return _SqliteStore._(database);
    } catch (_) {
      database.close();
      rethrow;
    }
  }

  Map<String, Object> readValues() {
    _ensureOpen();
    final result = <String, Object>{};
    for (final row in _database.select(
      'SELECT key, kind, value FROM local_values',
    )) {
      final key = row['key'] as String;
      final kind = row['kind'] as int;
      final value = row['value'] as String;
      result[key] = kind == 1 ? value == '1' : value;
    }
    return result;
  }

  Future<Map<String, Object>> commit(
    Map<String, Object> values, {
    Map<String, Object>? previousValues,
    bool replace = false,
  }) async {
    _ensureOpen();
    _database.execute('BEGIN IMMEDIATE');
    try {
      final previous = readValues();
      final baseline = previousValues ?? previous;
      values = Map.of(values);
      if (!replace) {
        for (final key in values.keys.toList()) {
          if ((key == 'history' || key.endsWith('.history')) &&
              values[key] != baseline[key] &&
              previous[key] != baseline[key]) {
            values[key] = mergeHistory(
              baseline[key] as String? ?? '[]',
              values[key] as String,
              previous[key] as String? ?? '[]',
            );
          }
        }
      }
      final remove = (replace ? previous : baseline).keys
          .where((key) => !values.containsKey(key))
          .toList();
      final update = values.entries
          .where((entry) => replace || baseline[entry.key] != entry.value)
          .toList();
      if (remove.isEmpty && update.isEmpty) {
        _database.execute('COMMIT');
        return previous;
      }
      final delete = _database.prepare(
        'DELETE FROM local_values WHERE key = ?',
      );
      try {
        for (final key in remove) {
          delete.execute([key]);
        }
      } finally {
        delete.close();
      }
      final upsert = _database.prepare('''
        INSERT INTO local_values(key, kind, value) VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET kind = excluded.kind, value = excluded.value
      ''');
      try {
        for (final entry in update) {
          final boolean = entry.value is bool;
          upsert.execute([
            entry.key,
            boolean ? 1 : 0,
            boolean
                ? ((entry.value as bool) ? '1' : '0')
                : entry.value as String,
          ]);
        }
      } finally {
        upsert.close();
      }
      final committed = readValues();
      _database.execute('COMMIT');
      return committed;
    } catch (error, stack) {
      if (!_database.autocommit) {
        try {
          _database.execute('ROLLBACK');
        } catch (_) {
          try {
            close();
          } catch (_) {
            _closed = true;
          }
        }
      }
      Error.throwWithStackTrace(error, stack);
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('本機資料庫已關閉');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _database.close();
  }
}
