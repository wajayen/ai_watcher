part of 'media_library.dart';

enum MediaHealthState {
  healthy,
  missing,
  changed,
  duplicate,
  unsafe,
  invalid,
  unreadable,
}

class MediaHealthEntry {
  const MediaHealthEntry(this.item, this.state, {this.decodeVerified = false});
  final LocalMediaItem item;
  final MediaHealthState state;
  final bool decodeVerified;
  bool get healthy => state == MediaHealthState.healthy;
  String get label => switch (state) {
    MediaHealthState.healthy => decodeVerified ? '完整解碼通過' : '快速檢查通過（未驗證解碼）',
    MediaHealthState.missing => '檔案遺失',
    MediaHealthState.changed => '大小已改變',
    MediaHealthState.duplicate => '多筆記錄共用路徑',
    MediaHealthState.unsafe => '目錄含連結或非一般檔案',
    MediaHealthState.invalid => '媒體格式或時長無效',
    MediaHealthState.unreadable => '無法讀取',
  };
}

extension MediaHealth on MediaLibrary {
  Future<bool> _healthPathSafe(LocalMediaItem item) async {
    var current = root!;
    final parts = path.split(item.file);
    for (var index = 0; index < parts.length; index++) {
      current = path.join(current, parts[index]);
      final type = await FileSystemEntity.type(current, followLinks: false);
      if (type == FileSystemEntityType.link ||
          (index < parts.length - 1 &&
              type != FileSystemEntityType.directory &&
              type != FileSystemEntityType.notFound) ||
          (index == parts.length - 1 &&
              type != FileSystemEntityType.file &&
              type != FileSystemEntityType.notFound)) {
        return false;
      }
    }
    return true;
  }

  Future<List<MediaHealthEntry>> inspectHealth({
    bool probeMedia = true,
    bool deep = true,
  }) => _task('檢查本機媒體', (_) async {
    final visible = items;
    if (visible.length > 10000) throw AppFailure('一次最多檢查一萬筆媒體');
    final owners = <String, int>{}, keys = <String, String>{};
    for (final item in _items) {
      _check();
      final key = keys[item.id] = await _mediaPathKey(root!, item.file);
      owners.update(key, (n) => n + 1, ifAbsent: () => 1);
    }
    final result = <MediaHealthEntry>[];
    for (final item in visible) {
      _check();
      if (!store.allowsSource(item.drama.source)) throw AppFailure('站源權限已變更');
      var state = MediaHealthState.healthy;
      var verified = false;
      try {
        if (!await _healthPathSafe(item)) {
          state = MediaHealthState.unsafe;
        } else {
          final file = File(fileFor(item));
          if (!await file.exists()) {
            state = MediaHealthState.missing;
          } else if (owners[keys[item.id]]! > 1) {
            state = MediaHealthState.duplicate;
          } else if (await file.length() != item.bytes) {
            state = MediaHealthState.changed;
          } else if (probeMedia || deep) {
            try {
              final before = await file.stat();
              final probe = await executor.probe(file.path);
              verifyMediaDuration(probe, item.duration);
              if (probe.video.isEmpty) throw AppFailure('沒有影片軌');
              _check();
              if (deep) {
                status = '完整解碼 ${result.length + 1}/${visible.length}';
                notifyListeners();
                await executor.run(
                  mediaDecodeArguments(file.path),
                  duration: probe.duration,
                  progress: (value) {
                    progress =
                        (result.length + value.clamp(0, 1)) / visible.length;
                    notifyListeners();
                  },
                );
                _check();
                final after = await file.stat();
                if (before.size != after.size ||
                    before.modified != after.modified) {
                  state = MediaHealthState.changed;
                } else {
                  verified = true;
                }
              }
            } catch (_) {
              _check();
              state = MediaHealthState.invalid;
            }
          }
        }
      } on FileSystemException {
        state = MediaHealthState.unreadable;
      }
      _check();
      result.add(MediaHealthEntry(item, state, decodeVerified: verified));
      progress = result.length / visible.length;
      status = '檢查 ${result.length}/${visible.length}';
      notifyListeners();
    }
    return result;
  }, readOnly: true);

  Future<int> repairExports(Iterable<String> selected) async {
    if (busy) throw AppFailure('請先等待目前工作結束');
    await reload();
    final ids = selected.toSet();
    final jobs = await repository.downloads();
    final repair = <DownloadJob>[];
    for (final item in items.where((item) => ids.contains(item.id))) {
      if (item.kind != 'export' || !await _healthPathSafe(item)) continue;
      final matching = jobs
          .where(
            (job) =>
                job.id == item.jobId &&
                job.completed &&
                job.drama.id == item.drama.id &&
                job.drama.source == item.drama.source,
          )
          .toList();
      if (matching.length == 1) repair.add(matching.single);
    }
    if (repair.isEmpty) throw AppFailure('沒有可從原始下載重建的匯出檔，原檔與索引已保留');
    await exportJobs(repair, force: true);
    return repair.length;
  }
}
