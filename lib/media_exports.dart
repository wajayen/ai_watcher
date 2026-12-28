part of 'media_library.dart';

bool _validShowFolder(String folder) {
  final components = folder.split(RegExp(r'[/\\]'));
  return !path.isAbsolute(folder) &&
      components.length == 2 &&
      components.first == 'exports' &&
      components.last.isNotEmpty &&
      !{'.', '..'}.contains(components.last) &&
      !components.last.contains(':');
}

String embySpecialNfo(LocalMediaItem item, int number) =>
    '<?xml version="1.0" encoding="utf-8"?>\n<episodedetails>'
    '<title>${xmlText(item.drama.title)} · 合併${isMovieDrama(item.drama) ? '分流' : '第'}${item.episodes.first}${isMovieDrama(item.drama) ? '' : '–第${item.episodes.last}集'}</title>'
    '<showtitle>${xmlText(item.drama.title)}</showtitle><season>0</season><episode>$number</episode>'
    '<displayseason>1</displayseason><displayepisode>${item.episodes.last + 1}</displayepisode>'
    '<plot>${xmlText(isMovieDrama(item.drama) ? '合併分流 ${item.episodes.first}–${item.episodes.last}，共 ${item.episodes.length} 條分流。\n${item.drama.description}' : '合併第 ${item.episodes.first}–${item.episodes.last} 集，共 ${item.episodes.length} 集。\n${item.drama.description}')}</plot>'
    '<uniqueid type="zhenguojian" default="true">${xmlText(item.special ? item.id : 'special-${item.id}')}</uniqueid></episodedetails>\n';

int? exportEpisodeNumber(String file) => int.tryParse(
  RegExp(r'^S01E([0-9]+)\.mkv$').firstMatch(path.basename(file))?.group(1) ??
      '',
);

extension MediaExportOperations on MediaLibrary {
  Future<String> _episodeExportPath(DownloadJob job, String show) async {
    final id = 'export-${job.id}';
    final previous = _items.where((item) => item.id == id).firstOrNull;
    if (previous != null &&
        exportEpisodeNumber(previous.file) != null &&
        !await _hasOtherMediaOwner(previous)) {
      return previous.file;
    }
    final used = <String>{
      for (final item in _items) await _mediaPathKey(root!, item.file),
    };
    var number = job.episode.number;
    for (var attempt = 0; attempt < 100000; attempt++, number++) {
      final relative = path.join(
        show,
        'Season 01',
        'S01E${number.toString().padLeft(3, '0')}.mkv',
      );
      if (used.contains(await _mediaPathKey(root!, relative))) continue;
      final file = File(path.join(root!, relative));
      if (await FileSystemEntity.type(file.path, followLinks: false) !=
              FileSystemEntityType.notFound ||
          await FileSystemEntity.type(
                path.setExtension(file.path, '.nfo'),
                followLinks: false,
              ) !=
              FileSystemEntityType.notFound) {
        continue;
      }
      return relative;
    }
    throw AppFailure('匯出集數位置已滿，原始檔案已保留');
  }

  Future<String> _showDirectory(Drama drama) async {
    final existing = _showFolders[drama.id];
    if (existing != null) return existing;
    final hash = sha256
        .convert(utf8.encode(drama.id))
        .toString()
        .substring(0, 12);
    final folder = path.join(
      'exports',
      '${_safeName(drama.title)} [${drama.source}-$hash]',
    );
    if (_showFolders.values.contains(folder)) {
      throw AppFailure('匯出目錄與另一部劇衝突，請檢查本機媒體記錄');
    }
    _showFolders[drama.id] = folder;
    try {
      _check();
      await _save();
    } catch (_) {
      _showFolders.remove(drama.id);
      rethrow;
    }
    return folder;
  }

  Future<String> packSeasonZip(
    Drama drama,
    List<DownloadJob> jobs,
  ) => _task('打包『${drama.title}』全季 ZIP', (temporary) async {
    final sorted =
        jobs.where((job) => job.completed && job.file.isNotEmpty).toList()
          ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
    if (sorted.isEmpty) {
      throw AppFailure('沒有可用的已完成集數檔案可供打包');
    }
    _check();
    final show = await _showDirectory(drama);
    final target = File(path.join(root!, show, '全季.zip'));
    await target.parent.create(recursive: true);
    final encoder = ZipFileEncoder();
    encoder.create(target.path, level: ZipFileEncoder.store);
    var packed = 0;
    for (final job in sorted) {
      _check();
      final source = File(job.file);
      if (!await source.exists()) continue;
      final entry =
          '第${job.episode.number.toString().padLeft(3, '0')}集${path.extension(source.path)}';
      await encoder.addFile(source, entry);
      packed++;
      progress = packed / sorted.length;
      notifyListeners();
    }
    await encoder.close();
    if (packed == 0) throw AppFailure('所有集數檔案皆缺失，無法打包');
    return path.join(show, '全季.zip');
  });

  Future<String> _showMetadataContent(
    Drama drama,
    Directory showDirectory,
  ) async {
    final poster = File(path.join(showDirectory.path, 'poster.jpg'));
    var hasPoster = await poster.exists();
    if (store.exportPosters &&
        !hasPoster &&
        !const bool.fromEnvironment('DISABLE_REMOTE_IMAGES')) {
      try {
        final cover = await repository.cover(drama);
        _check();
        await File(cover).copy(poster.path);
        hasPoster = true;
      } catch (_) {
        _check();
      }
    }
    _check();
    return embyShowNfo(drama, localPoster: hasPoster);
  }

  Future<void> _copyOutput(File source, File target, int bytes) async {
    final output = await target.open(mode: FileMode.write);
    var copied = 0;
    try {
      await for (final block in source.openRead()) {
        _check();
        await output.writeFrom(block);
        copied += block.length;
        progress = bytes > 0 ? .4 * copied / bytes : 0;
        notifyListeners();
      }
      await output.flush();
    } finally {
      await output.close();
    }
    _check();
    if (copied != bytes) throw AppFailure('複製成品時檔案發生變更，請重試；原成品會保留');
  }

  Future<LocalMediaItem> exportMerged(LocalMediaItem selected) => _task(
    '準備匯出特別篇',
    (temporary) async {
      final source = _items
          .where((item) => item.id == selected.id && item.merged)
          .firstOrNull;
      if (source == null || source.episodes.isEmpty) {
        throw AppFailure('合併成品不存在，請重新整理後重試');
      }
      final file = File(fileFor(source));
      if (!await file.exists() || await file.length() != source.bytes) {
        throw AppFailure('合併成品缺漏或不完整，請重新合併');
      }
      final drama = repository.catalogUpdates.current(source.drama);
      final folder = await _showDirectory(drama);
      final key = '${source.drama.id}\u0000${source.id}';
      var number = _specialNumbers[key];
      if (number == null) {
        final prefix = '${source.drama.id}\u0000';
        var highest = 0;
        for (final entry in _specialNumbers.entries.where(
          (entry) => entry.key.startsWith(prefix),
        )) {
          if (entry.value > highest) highest = entry.value;
        }
        number = highest + 1;
        if (number > 100000) throw AppFailure('特別篇數量已達上限');
        _specialNumbers[key] = number;
        try {
          await _save();
        } catch (_) {
          _specialNumbers.remove(key);
          rethrow;
        }
      }
      final relative = path.join(
        folder,
        'Season 00',
        'S00E${number.toString().padLeft(3, '0')}.mkv',
      );
      final target = File(path.join(root!, relative));
      final staged = File(path.join(temporary.path, 'special.mkv'));
      await _copyOutput(file, staged, source.bytes);
      final checked = await executor.probe(staged.path);
      verifyMediaDuration(checked, source.duration);
      await _decodeOutput(staged.path, checked.duration, base: .4, weight: .55);
      await target.parent.create(recursive: true);
      _check();
      final item = LocalMediaItem(
        id: 'special-${source.id}',
        drama: drama,
        file: relative,
        kind: 'special',
        episodes: source.episodes,
        duration: checked.duration,
        bytes: source.bytes,
        created: DateTime.now(),
        sourceVersion: '${source.id}-${source.bytes}-${source.sourceVersion}',
        decodeVerified: true,
        specialNumber: number,
      );
      final showMetadata = await _showMetadataContent(
        drama,
        target.parent.parent,
      );
      final previous = List<LocalMediaItem>.of(_items);
      _items.removeWhere((entry) => entry.id == item.id);
      _items.add(item);
      try {
        _check();
        await _commitMediaFiles(
          files: {target: staged},
          texts: {
            File(path.join(target.parent.parent.path, 'tvshow.nfo')):
                showMetadata,
            File(path.setExtension(target.path, '.nfo')): embySpecialNfo(
              item,
              number,
            ),
          },
        );
      } catch (_) {
        _items = previous;
        rethrow;
      }
      return item;
    },
    sources: {selected.drama.source},
  );
}
