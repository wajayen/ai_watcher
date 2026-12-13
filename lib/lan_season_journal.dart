import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'models.dart';

class LanSeasonJournal {
  LanSeasonJournal(this.preferences, this.key);
  final SharedPreferences preferences;
  final String key;

  List<DownloadJob> restore(Drama drama) {
    final encoded = preferences.getString(key);
    if (encoded == null) return [];
    final value = jsonDecode(encoded) as Map;
    if (value['version'] != 1) throw const FormatException('整季恢復資料版本不相容');
    final rows = (value['jobs'] as List)
        .map(
          (row) => DownloadJob.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (rows.length > 10000 ||
        rows.any(
          (job) =>
              job.drama.id != drama.id ||
              job.drama.source != drama.source ||
              !job.completed,
        )) {
      throw const FormatException('整季恢復清單無效');
    }
    return rows;
  }

  Future<void> save(List<DownloadJob> jobs) async {
    if (jobs.length > 10000) throw const FormatException('整季清單過大');
    final value = jsonEncode({
      'version': 1,
      'jobs': [
        for (final job in jobs)
          {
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
      ],
    });
    if (!await preferences.setString(key, value)) {
      throw StateError('整季恢復資料保存失敗');
    }
  }

  Future<void> clear() async {
    if (!await preferences.remove(key)) throw StateError('整季恢復資料清理失敗');
  }
}
