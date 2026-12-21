import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'local_database.dart';

class LocalSnapshot {
  LocalSnapshot(this.preferences) : database = null {
    reloadValues();
  }
  LocalSnapshot.fromValues(
    this.preferences,
    this.database,
    Map<String, Object> values,
  ) : _values = Map.of(values);
  LocalSnapshot.empty(this.preferences, [this.database]);

  static const storageKey = 'localSnapshot.v1';
  static const _manifestKey = 'localSnapshot.manifest.v2';
  static const _chunkPrefix = 'localSnapshot.data.v2.';
  static const _chunkSize = 512 * 1024;
  static const _maxSnapshotBytes = 256 * 1024 * 1024;
  static const libraryKeys = {
    'history',
    'favorites',
    'followStates',
    'mediaHistory',
    'source',
    'visibleSources',
    'hideVip',
    'playback',
    'downloadPreferences',
    'catalogView',
    'recentSearches',
    'lanRecords',
    'lanSettings',
    'lanReceipts',
  };
  static const globalKeys = {
    'profiles',
    'activeProfile',
    'displayMode',
    'themeMode',
    'autoExport',
    'exportPosters',
  };
  final SharedPreferences preferences;
  final LocalDatabase? database;
  Map<String, Object> _values = {};

  static bool owns(String key) =>
      globalKeys.contains(key) ||
      libraryKeys.contains(key) ||
      RegExp(
        r'^profile\.[a-zA-Z0-9_-]{1,64}\.(history|favorites|followStates|mediaHistory|source|visibleSources|hideVip|playback|downloadPreferences|catalogView|recentSearches|lanRecords|lanSettings|lanReceipts)$',
      ).hasMatch(key);

  Map<String, Object> get values => Map.of(_values);
  String? getString(String key) => _values[key] as String?;
  bool? getBool(String key) => _values[key] as bool?;

  void reloadValues() {
    final manifestRaw = preferences.getString(_manifestKey);
    final raw = manifestRaw == null ? preferences.getString(storageKey) : null;
    if (manifestRaw != null) {
      final manifest = jsonDecode(manifestRaw) as Map;
      if (manifest['version'] != 2 ||
          manifest['generation'] is! String ||
          manifest['chunks'] is! int ||
          (manifest['chunks'] as int) < 1 ||
          (manifest['chunks'] as int) > 1024) {
        throw const FormatException('本機設定快照索引無效');
      }
      final generation = manifest['generation'] as String;
      final chunks = manifest['chunks'] as int;
      final content = StringBuffer();
      for (var index = 0; index < chunks; index++) {
        final chunk = preferences.getString('$_chunkPrefix$generation.$index');
        if (chunk == null) throw const FormatException('本機設定快照分片遺失');
        content.write(chunk);
      }
      _readContent(content.toString());
      return;
    }
    if (raw == null) {
      _values = {
        for (final key in preferences.getKeys().where(owns))
          key: preferences.get(key)!,
      };
      _validate(_values);
      return;
    }
    _readContent(raw);
  }

  void _readContent(String raw) {
    final decoded = jsonDecode(raw) as Map;
    if (decoded['version'] != 1 || decoded['values'] is! Map) {
      throw const FormatException('本機設定快照無效');
    }
    final values = Map<String, Object>.from(decoded['values'] as Map);
    if (!values.containsKey('profiles')) {
      throw const FormatException('本機設定快照無效');
    }
    _validate(values);
    _values = values;
  }

  void _validate(Map<String, Object> values) {
    for (final entry in values.entries) {
      final boolean = {
        'hideVip',
        'autoExport',
        'exportPosters',
      }.contains(entry.key.split('.').last);
      if (!owns(entry.key) ||
          (boolean ? entry.value is! bool : entry.value is! String)) {
        throw const FormatException('本機設定欄位無效');
      }
    }
  }

  Future<void> commit(
    Map<String, Object> values, {
    bool replace = false,
  }) async {
    if (values.keys.any((key) => !owns(key))) throw StateError('無效的本機設定欄位');
    if (database case final database?) {
      _values = await database.commit(
        values,
        previousValues: _values,
        replace: replace,
      );
      return;
    }
    final content = jsonEncode({'version': 1, 'values': values});
    final bytes = utf8.encode(content).length;
    if (bytes > _maxSnapshotBytes) {
      throw StateError('本機記錄超過安全儲存上限，請先匯出備份並清理記錄');
    }
    final previousManifest = preferences.getString(_manifestKey);
    final previousGeneration = _generationFrom(previousManifest);
    final previousChunks = _chunkCountFrom(previousManifest);
    final previousStamp =
        int.tryParse(previousGeneration ?? '', radix: 36) ?? 0;
    final now = DateTime.now().microsecondsSinceEpoch;
    final generation = (now > previousStamp ? now : previousStamp + 1)
        .toRadixString(36);
    final chunks = _split(content);
    try {
      for (var index = 0; index < chunks.length; index++) {
        final stored = await preferences.setString(
          '$_chunkPrefix$generation.$index',
          chunks[index],
        );
        if (!stored) throw StateError('本機設定分片無法儲存');
      }
      final manifest = jsonEncode({
        'version': 2,
        'generation': generation,
        'chunks': chunks.length,
      });
      if (!await preferences.setString(_manifestKey, manifest)) {
        throw StateError('本機設定索引無法儲存');
      }
    } catch (_) {
      try {
        await preferences.reload();
        if (preferences.getString(_manifestKey) != previousManifest) {
          if (previousManifest == null) {
            await preferences.remove(_manifestKey);
          } else if (!await preferences.setString(
            _manifestKey,
            previousManifest,
          )) {
            throw StateError('無法還原原始設定索引');
          }
          await preferences.reload();
          if (preferences.getString(_manifestKey) != previousManifest) {
            throw StateError('無法還原原始設定索引');
          }
        }
      } catch (_) {
        throw const SnapshotRecoveryRequired();
      }
      try {
        await _removeGeneration(generation, chunks.length);
      } catch (_) {}
      throw StateError('無法儲存，原有記錄已保留；請檢查儲存空間與權限後重試');
    }
    _values = Map.of(values);
    try {
      await _removeGeneration(previousGeneration, previousChunks);
      await preferences.remove(storageKey);
    } catch (_) {}
  }

  List<String> _split(String content) {
    final chunks = <String>[];
    var start = 0;
    while (start < content.length) {
      var end = (start + _chunkSize).clamp(0, content.length);
      if (end < content.length) {
        final codeUnit = content.codeUnitAt(end - 1);
        if (codeUnit >= 0xD800 && codeUnit <= 0xDBFF) end--;
      }
      chunks.add(content.substring(start, end));
      start = end;
    }
    return chunks;
  }

  String? _generationFrom(String? manifest) {
    if (manifest == null) return null;
    try {
      final decoded = jsonDecode(manifest) as Map;
      return decoded['generation'] as String?;
    } catch (_) {
      return null;
    }
  }

  Future<void> _removeGeneration(String? generation, int? chunkCount) async {
    if (generation == null) return;
    final count = chunkCount ?? 0;
    for (var index = 0; index < count; index++) {
      await preferences.remove('$_chunkPrefix$generation.$index');
    }
  }

  int _chunkCountFrom(String? manifest) {
    if (manifest == null) return 0;
    try {
      final decoded = jsonDecode(manifest) as Map;
      return decoded['chunks'] as int;
    } catch (_) {}
    return 0;
  }
}

class SnapshotRecoveryRequired implements Exception {
  const SnapshotRecoveryRequired();
  @override
  String toString() => '無法確認本機設定儲存結果，已鎖定存取；請重新讀取設定或還原備份';
}
