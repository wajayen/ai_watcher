part of 'media_library.dart';

class _MediaIndexSnapshot {
  _MediaIndexSnapshot(
    this.data, {
    this.rejected = 0,
    this.backup = false,
    this.usable = true,
    this.originalDigest,
    this.existed = false,
  });
  final Map<String, dynamic> data;
  final int rejected;
  final bool backup, usable, existed;
  final String? originalDigest;
  bool get damaged => rejected > 0 || backup || !usable;
}

_MapIndexResult _normalizeMediaIndex(Map raw) {
  if (raw['items'] is! List) throw const FormatException('媒體索引格式無效');
  final rows = <LocalMediaItem>[], ids = <String>{};
  final folders = <String, String>{},
      owners = <String, String>{},
      numbers = <String, int>{};
  final numberOwners = <String, String>{};
  var rejected = 0;
  for (final value in raw['items'] as List) {
    try {
      final item = LocalMediaItem.fromJson(
        Map<String, dynamic>.from(value as Map),
      );
      if (item.id.isEmpty ||
          item.id.length > 512 ||
          ids.contains(item.id) ||
          !{'merged', 'export', 'special'}.contains(item.kind) ||
          item.episodes.isEmpty ||
          item.episodes.length > 10000 ||
          item.episodes.any((n) => n < 1) ||
          item.bytes < 0 ||
          !item.duration.isFinite ||
          item.duration < 0) {
        throw const FormatException('媒體記錄無效');
      }
      final folder = path.dirname(path.dirname(item.file));
      if (!item.merged &&
          _validShowFolder(folder) &&
          owners[folder] != null &&
          owners[folder] != item.drama.id) {
        throw const FormatException('匯出目錄衝突');
      }
      String? specialKey, slot;
      if (item.special &&
          item.specialNumber > 0 &&
          item.id.startsWith('special-')) {
        if (item.specialNumber > 100000) throw const FormatException('特別篇編號無效');
        specialKey = '${item.drama.id}\u0000${item.id.substring(8)}';
        slot = '${item.drama.id}\u0000${item.specialNumber}';
        if (numberOwners.containsKey(slot)) {
          throw const FormatException('特別篇編號重複');
        }
      }
      ids.add(item.id);
      rows.add(item);
      if (!item.merged && _validShowFolder(folder)) {
        owners[folder] = item.drama.id;
        folders.putIfAbsent(item.drama.id, () => folder);
      }
      if (specialKey != null) {
        numbers[specialKey] = item.specialNumber;
        numberOwners[slot!] = specialKey;
      }
    } catch (_) {
      rejected++;
    }
  }
  final skipped = <String>[];
  final rawSkipped = raw['skipped'];
  if (rawSkipped != null && rawSkipped is! List) {
    rejected++;
  } else {
    for (final value in rawSkipped as List? ?? []) {
      if (value is String && value.length <= 512) {
        skipped.add(value);
      } else {
        rejected++;
      }
    }
  }
  final rawFolders = raw['showFolders'];
  if (rawFolders != null && rawFolders is! Map) {
    rejected++;
  } else {
    for (final entry in (rawFolders as Map? ?? {}).entries) {
      if (entry.key is! String ||
          entry.value is! String ||
          !_validShowFolder(entry.value as String) ||
          owners[entry.value] != null && owners[entry.value] != entry.key ||
          folders[entry.key] != null && folders[entry.key] != entry.value) {
        rejected++;
        continue;
      }
      folders[entry.key as String] = entry.value as String;
      owners[entry.value as String] = entry.key as String;
    }
  }
  final rawNumbers = raw['specialNumbers'];
  if (rawNumbers != null && rawNumbers is! Map) {
    rejected++;
  } else {
    for (final entry in (rawNumbers as Map? ?? {}).entries) {
      final number = entry.value;
      if (entry.key is! String ||
          number is! int ||
          number < 1 ||
          number > 100000) {
        rejected++;
        continue;
      }
      final key = entry.key as String,
          slot = '${entry.key.split('\u0000').first}\u0000$number';
      if (numbers.containsKey(key)) {
        if (numbers[key] != number) rejected++;
        continue;
      }
      if (numberOwners.containsKey(slot)) {
        rejected++;
        continue;
      }
      numbers[key] = number;
      numberOwners[slot] = key;
    }
  }
  return _MapIndexResult({
    'items': rows.map((row) => row.toJson()).toList(),
    'skipped': skipped,
    'showFolders': folders,
    'specialNumbers': numbers,
  }, rejected);
}

class _MapIndexResult {
  _MapIndexResult(this.data, this.rejected);
  final Map<String, dynamic> data;
  final int rejected;
}

extension MediaIndexRecovery on MediaLibrary {
  Future<List<int>> _indexBytes(File file) async {
    if (await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.file) {
      throw const FormatException('索引不是一般檔案');
    }
    final reader = await file.open();
    try {
      final bytes = await reader.read(16 * 1024 * 1024 + 1);
      if (bytes.length > 16 * 1024 * 1024) throw const FormatException('索引過大');
      return bytes;
    } finally {
      await reader.close();
    }
  }

  Future<_MediaIndexSnapshot> _readMediaIndex(String directory) async {
    final file = File(path.join(directory, 'media-library.json'));
    final backup = File(path.join(directory, 'media-library.last-good.json'));
    final existed =
        await FileSystemEntity.type(file.path, followLinks: false) !=
        FileSystemEntityType.notFound;
    String? digest;
    try {
      final bytes = await _indexBytes(file);
      digest = sha256.convert(bytes).toString();
      final result = _normalizeMediaIndex(
        jsonDecode(utf8.decode(bytes)) as Map,
      );
      return _MediaIndexSnapshot(
        result.data,
        rejected: result.rejected,
        originalDigest: digest,
        existed: existed,
      );
    } catch (_) {}
    if (!existed && !await backup.exists()) {
      return _MediaIndexSnapshot({'items': []});
    }
    try {
      final result = _normalizeMediaIndex(
        jsonDecode(utf8.decode(await _indexBytes(backup))) as Map,
      );
      return _MediaIndexSnapshot(
        result.data,
        rejected: result.rejected,
        backup: true,
        originalDigest: digest,
        existed: existed,
      );
    } catch (_) {
      return _MediaIndexSnapshot(
        {'items': []},
        usable: false,
        originalDigest: digest,
        existed: existed,
      );
    }
  }

  Future<void> repairMediaIndex() => _task('保存救援索引', (_) async {
    final snapshot = _indexSnapshot;
    if (snapshot == null || !snapshot.damaged || !snapshot.usable) {
      throw AppFailure('沒有可驗證的救援索引；原影片與原索引已保留');
    }
    final file = File(path.join(root!, 'media-library.json'));
    if (snapshot.existed) {
      if (snapshot.originalDigest == null) {
        throw AppFailure('原索引無法安全備份，請先另行備份；尚未覆寫');
      }
      final bytes = await _indexBytes(file);
      if (sha256.convert(bytes).toString() != snapshot.originalDigest) {
        throw AppFailure('索引已變更，請重新檢查後再修復');
      }
      final target = File(
        path.join(
          root!,
          'media-library.damaged-${snapshot.originalDigest}.json',
        ),
      );
      if (await FileSystemEntity.type(target.path, followLinks: false) ==
          FileSystemEntityType.notFound) {
        await target.writeAsBytes(bytes, flush: true);
      }
      if (sha256.convert(await _indexBytes(target)).toString() !=
          snapshot.originalDigest) {
        throw AppFailure('原索引備份核對失敗，尚未覆寫');
      }
    } else if (await file.exists()) {
      throw AppFailure('索引已變更，請重新檢查');
    }
    _check();
    await _commitMediaFiles();
    await _reload(duringTask: true);
  }, allowDamagedIndex: true);
}
