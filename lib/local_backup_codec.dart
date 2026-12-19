import 'dart:convert';
import 'dart:typed_data';
import 'local_profiles.dart';
import 'lan_sync_models.dart';
import 'models.dart';
import 'follow_state.dart';
import 'playback_preferences.dart';
import 'download_preferences.dart';
import 'catalog_sort.dart';

class LocalBackupCodec {
  static const byteLimit = 8 * 1024 * 1024;

  static Future<String?> read(
    Stream<List<int>> stream, {
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return null;
    final bytes = BytesBuilder(copy: true);
    await for (final chunk in stream) {
      if (!isCurrent()) return null;
      if (chunk.length > byteLimit - bytes.length) {
        throw const FormatException('備份檔案過大');
      }
      bytes.add(chunk);
    }
    return isCurrent() ? utf8.decode(bytes.takeBytes()) : null;
  }

  static List<LocalProfile> readProfiles(dynamic records) {
    final profiles = (records as List)
        .map(
          (row) => LocalProfile.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (profiles.isEmpty ||
        profiles.length > 20 ||
        profiles.map((profile) => profile.id).toSet().length !=
            profiles.length ||
        profiles.where((profile) => profile.admin).length != 1 ||
        (profiles.length > 1 &&
            !profiles.firstWhere((profile) => profile.admin).protected)) {
      throw const FormatException('使用者設定無效');
    }
    return profiles;
  }

  static Map<String, LanRecord>? readFollowSync(Map library) {
    final raw = library['followSync'];
    if (raw == null) return null;
    if (raw is! List || raw.length > LanDocument.limit) {
      throw const FormatException('備份同步記錄數量無效');
    }
    final records = <String, LanRecord>{};
    for (final row in raw) {
      final record = LanRecord.fromJson(row);
      if (records.containsKey(record.id)) {
        throw const FormatException('備份同步記錄重複');
      }
      records[record.id] = record;
    }
    final favorites = (library['favorites'] as List)
        .map((row) => (row as Map)['id'])
        .toSet();
    final followed = records.values
        .where((record) => record.followed)
        .map((record) => record.id)
        .toSet();
    if (favorites.length != followed.length ||
        !followed.containsAll(favorites)) {
      throw const FormatException('備份同步記錄與追劇清單不一致');
    }
    return records;
  }

  static Map<String, dynamic> decode(String content) {
    if (utf8.encode(content).length > byteLimit) {
      throw const FormatException('備份檔案過大');
    }
    final data = jsonDecode(content) as Map<String, dynamic>;
    if (data['schema'] != 1 || data['app'] != 'zhenguojian') {
      throw const FormatException('不支持的备份格式');
    }
    final profiles = readProfiles(data['profiles']);
    if (data.containsKey('themeMode') &&
        !{'light', 'dark', 'system'}.contains(data['themeMode'])) {
      throw const FormatException('備份主題設定無效');
    }
    final libraries = data['libraries'] as Map;
    for (final profile in profiles) {
      final library = libraries[profile.id] as Map;
      final history = library['history'] as List,
          favorites = library['favorites'] as List;
      final media = library['mediaHistory'] as Map? ?? {};
      if (media.length > 300 ||
          history.length > 300 ||
          favorites.length > 20000) {
        throw const FormatException('備份記錄過多');
      }
      for (final row in [...history, ...media.values]) {
        WatchEntry.fromJson(Map<String, dynamic>.from(row as Map));
      }
      for (final row in favorites) {
        Drama.fromJson(Map<String, dynamic>.from(row as Map));
      }
      final states = library['followStates'] as Map? ?? {};
      final favoriteIds = favorites.map((row) => (row as Map)['id']).toSet();
      readFollowSync(library);
      if (states.length > 20000 ||
          states.keys.any((id) => id is! String || !favoriteIds.contains(id))) {
        throw const FormatException('備份追劇狀態無效');
      }
      for (final row in states.values) {
        FollowState.fromJson(Map<String, dynamic>.from(row as Map));
      }
      if (library['hideVip'] is! bool || library['source'] is! String) {
        throw const FormatException('備份設定無效');
      }
      final visibleSources = library['visibleSources'];
      if (visibleSources != null &&
          (visibleSources is! List ||
              visibleSources.any(
                (id) =>
                    id is! String ||
                    !SourceSite.retiredIDs.contains(id) &&
                        (!SourceSite.knownValues.any((site) => site.id == id) ||
                            !profile.allows(id)),
              ))) {
        throw const FormatException('備份站源顯示設定無效');
      }
      PlaybackPreferences.fromJson(
        Map<String, dynamic>.from(library['playback'] as Map? ?? {}),
      );
      DownloadPreferences.fromJson(
        Map<String, dynamic>.from(library['downloadPreferences'] as Map? ?? {}),
      );
      CatalogView.fromJson(
        Map<String, dynamic>.from(library['catalogView'] as Map? ?? {}),
      );
      final searches = library['recentSearches'] as List? ?? [];
      if (searches.length > 20 ||
          searches.any(
            (value) => value is! String || value.runes.length > 80,
          )) {
        throw const FormatException('備份搜尋記錄無效');
      }
    }
    return data;
  }
}
