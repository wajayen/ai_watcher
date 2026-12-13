import 'dart:convert';
import 'local_store.dart';
import 'models.dart';

class LanSeasonJournal {
  LanSeasonJournal(this.store, this.key);
  final LocalStore store;
  final String key;
  String? warning;
  Future<Map<String, String>> _command(
    String operation, [
    Map<String, Object?> values = const {},
  ]) =>
      store.transferJournal({'operation': operation, 'scope': key, ...values});

  Future<List<DownloadJob>> restore(Drama drama) async {
    var rows = await _command('read');
    final rawLegacy = store.preferences.get(key);
    if (rawLegacy != null && rawLegacy is! String) {
      await _quarantineLegacy(jsonEncode(rawLegacy));
      if (!await store.preferences.remove(key)) throw StateError('舊恢復資料清理失敗');
    }
    final legacy = rawLegacy is String ? rawLegacy : null;
    if (rows.isEmpty && legacy != null) {
      try {
        if (legacy.length > 32 * 1024 * 1024) {
          throw const FormatException('恢復資料過大');
        }
        final value = jsonDecode(legacy) as Map;
        if (value['version'] != 1 || (value['jobs'] as List).length > 10000) {
          throw const FormatException('恢復版本無效');
        }
        final jobs = (value['jobs'] as List)
            .map((row) => _job(Map<String, dynamic>.from(row as Map), drama))
            .toList();
        await save(jobs);
      } on FormatException {
        await _quarantineLegacy(legacy);
      } on TypeError {
        await _quarantineLegacy(legacy);
      }
      if (!await store.preferences.remove(key)) throw StateError('舊恢復資料清理失敗');
      rows = await _command('read');
    }
    warning ??= rows.remove('@warning');
    final jobs = <DownloadJob>[];
    for (final row in rows.entries) {
      try {
        final value = jsonDecode(row.value) as Map;
        if (value['version'] != 1) throw const FormatException('恢復版本無效');
        final job = _job(Map<String, dynamic>.from(value['job'] as Map), drama);
        if (job.id != row.key) throw const FormatException('恢復工作識別無效');
        jobs.add(job);
      } on FormatException {
        await _quarantineRow(row.key);
      } on TypeError {
        await _quarantineRow(row.key);
      }
    }
    return jobs;
  }

  DownloadJob _job(Map<String, dynamic> row, Drama drama) {
    final job = DownloadJob.fromJson(row);
    if (job.id.isEmpty ||
        job.id.length > 512 ||
        job.drama.id != drama.id ||
        job.drama.source != drama.source ||
        !job.completed ||
        job.episode.number < 1) {
      throw const FormatException('整季恢復清單無效');
    }
    return job;
  }

  Future<void> _quarantineLegacy(String value) async {
    await _command('quarantine', {'entry': '@legacy', 'payload': value});
    warning = '已隔離損毀的恢復資料，重新核對來源清單';
  }

  Future<void> _quarantineRow(String id) async {
    await _command('quarantine', {'entry': id});
    warning = '已隔離損毀的恢復資料，重新核對來源清單';
  }

  Future<void> save(List<DownloadJob> jobs) async {
    final entries = <String, String>{};
    var bytes = 0;
    for (final job in jobs) {
      if (entries.containsKey(job.id)) throw const FormatException('恢復工作重複');
      entries[job.id] = jsonEncode({
        'version': 1,
        'job': {
          'id': job.id,
          'drama': job.drama.toJson(),
          'chapter': {
            'id': job.episode.id,
            'title': job.episode.title,
            'currentEpisode': job.episode.number,
            'sequenceOrder': job.episode.sequenceOrder,
            'sequenceCount': job.episode.sequenceCount,
            'sequenceRevision': job.episode.sequenceRevision,
          },
          'index': job.episode.number,
          'state': 'completed',
          'bytes': job.bytes,
          'actualQuality': job.actualQuality,
        },
      });
      bytes += entries[job.id]!.length;
      if (bytes > 32 * 1024 * 1024) throw const FormatException('恢復清單過大');
    }
    await _command('replace', {'entries': entries});
  }

  Future<void> complete(String id) async {
    await _command('complete', {'entry': id});
  }

  Future<void> clear() async {
    await _command('clear');
  }
}
