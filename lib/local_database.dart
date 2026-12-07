import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/sqlite3.dart';

class LocalDatabase {
  LocalDatabase._(this._database);

  final Database _database;
  bool _closed = false;

  static Future<LocalDatabase> open() async {
    final directory = await getApplicationSupportDirectory();
    return openAt(p.join(directory.path, 'watcher-local.sqlite'));
  }

  static LocalDatabase openAt(String path) {
    final database = sqlite3.open(path);
    try {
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
      return LocalDatabase._(database);
    } catch (_) {
      database.dispose();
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
        delete.dispose();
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
        upsert.dispose();
      }
      final committed = readValues();
      _database.execute('COMMIT');
      return committed;
    } catch (_) {
      _database.execute('ROLLBACK');
      rethrow;
    }
  }

  void _ensureOpen() {
    if (_closed) throw StateError('本機資料庫已關閉');
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _database.dispose();
  }
}
