import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

class TransferJournalStore {
  TransferJournalStore(this.database) {
    database.execute(
      'CREATE TABLE IF NOT EXISTS transfer_entries (scope TEXT NOT NULL, entry TEXT NOT NULL, profile TEXT NOT NULL, payload TEXT NOT NULL, digest TEXT NOT NULL, PRIMARY KEY(scope, entry))',
    );
    database.execute(
      'CREATE TABLE IF NOT EXISTS transfer_quarantine (id INTEGER PRIMARY KEY, scope TEXT NOT NULL, entry TEXT NOT NULL, payload TEXT NOT NULL, reason TEXT NOT NULL)',
    );
  }
  final Database database;
  String digest(String value) => sha256.convert(utf8.encode(value)).toString();
  String profile(String scope) {
    if (!scope.startsWith('lan-season-v1:')) return '';
    final parts = jsonDecode(scope.substring(14)) as List;
    return parts.first as String;
  }

  Map<String, String> command(Map<String, Object?> data) {
    final operation = data['operation'] as String;
    final scope = data['scope'] as String? ?? '';
    if (scope.length > 4096) throw const FormatException('恢復工作識別過長');
    database.execute('BEGIN IMMEDIATE');
    try {
      final result = <String, String>{};
      if (operation == 'read') {
        final rows = database.select(
          'SELECT entry, payload, digest FROM transfer_entries WHERE scope = ? ORDER BY entry LIMIT 10001',
          [scope],
        );
        if (rows.length > 10000) throw const FormatException('恢復工作過多');
        for (final row in rows) {
          final entry = row['entry'] as String,
              payload = row['payload'] as String;
          if (payload.length > 65536 || digest(payload) != row['digest']) {
            quarantine(scope, entry, payload, 'checksum');
            result['@warning'] = '已隔離損毀的恢復資料，重新核對來源清單';
          } else {
            result[entry] = payload;
          }
        }
      } else if (operation == 'replace') {
        final rows = Map<String, String>.from(data['entries'] as Map);
        if (rows.length > 10000 ||
            rows.entries.any(
              (e) =>
                  e.key.isEmpty ||
                  e.key.startsWith('@') ||
                  e.key.length > 512 ||
                  e.value.length > 65536,
            )) {
          throw const FormatException('恢復工作格式無效');
        }
        database.execute('DELETE FROM transfer_entries WHERE scope = ?', [
          scope,
        ]);
        final insert = database.prepare(
          'INSERT INTO transfer_entries(scope, entry, profile, payload, digest) VALUES (?, ?, ?, ?, ?)',
        );
        try {
          for (final e in rows.entries) {
            insert.execute([
              scope,
              e.key,
              profile(scope),
              e.value,
              digest(e.value),
            ]);
          }
        } finally {
          insert.close();
        }
      } else if (operation == 'complete') {
        database.execute(
          'DELETE FROM transfer_entries WHERE scope = ? AND entry = ?',
          [scope, data['entry'] as String],
        );
      } else if (operation == 'quarantine') {
        final entry = data['entry'] as String;
        final rows = database.select(
          'SELECT payload FROM transfer_entries WHERE scope = ? AND entry = ?',
          [scope, entry],
        );
        quarantine(
          scope,
          entry,
          data['payload'] as String? ??
              (rows.isEmpty ? '' : rows.single['payload'] as String),
          'schema',
        );
      } else if (operation == 'clear') {
        database.execute('DELETE FROM transfer_entries WHERE scope = ?', [
          scope,
        ]);
      } else if (operation == 'profileClear') {
        database.execute('DELETE FROM transfer_entries WHERE profile = ?', [
          data['profile'] as String,
        ]);
        for (final row in database.select(
          'SELECT DISTINCT scope FROM transfer_quarantine',
        )) {
          if (profile(row['scope'] as String) == data['profile']) {
            database.execute(
              'DELETE FROM transfer_quarantine WHERE scope = ?',
              [row['scope']],
            );
          }
        }
      } else if (operation == 'summary') {
        for (final row in database.select(
          'SELECT scope, COUNT(*) AS total FROM transfer_entries GROUP BY scope',
        )) {
          result[row['scope'] as String] = '${row['total']}';
        }
      } else {
        throw const FormatException('不支援的恢復操作');
      }
      database.execute('COMMIT');
      return result;
    } catch (_) {
      if (!database.autocommit) database.execute('ROLLBACK');
      rethrow;
    }
  }

  void quarantine(String scope, String entry, String payload, String reason) {
    database.execute(
      'INSERT INTO transfer_quarantine(scope, entry, payload, reason) VALUES (?, ?, ?, ?)',
      [
        scope,
        entry,
        payload.substring(0, payload.length > 65536 ? 65536 : payload.length),
        reason,
      ],
    );
    database.execute(
      'DELETE FROM transfer_entries WHERE scope = ? AND entry = ?',
      [scope, entry],
    );
    database.execute(
      'DELETE FROM transfer_quarantine WHERE id NOT IN (SELECT id FROM transfer_quarantine ORDER BY id DESC LIMIT 100)',
    );
  }
}
