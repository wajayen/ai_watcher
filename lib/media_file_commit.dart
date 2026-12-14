part of 'media_library.dart';

extension MediaFileCommit on MediaLibrary {
  Future<File> _commitTarget(String directory, String relative) async {
    if (path.isAbsolute(relative) ||
        relative
            .split(RegExp(r'[/\\]'))
            .any((part) => part == '..' || part.startsWith('.media-commit-'))) {
      throw AppFailure('成品提交路徑無效');
    }
    final target = File(path.join(directory, relative));
    if (!path.isWithin(directory, target.path)) {
      throw AppFailure('成品提交路徑超出媒體目錄');
    }
    await target.parent.create(recursive: true);
    final parent = await target.parent.resolveSymbolicLinks();
    if (parent != directory && !path.isWithin(directory, parent)) {
      throw AppFailure('成品目錄連結無效');
    }
    final type = await FileSystemEntity.type(target.path, followLinks: false);
    if (type != FileSystemEntityType.notFound &&
        type != FileSystemEntityType.file) {
      throw AppFailure('成品位置不是一般檔案');
    }
    return target;
  }

  Future<void> _recoverMediaCommit(
    Directory transaction,
    String directory,
  ) async {
    final journal = File(path.join(transaction.path, 'journal.json'));
    if (!await journal.exists()) {
      await transaction.delete(recursive: true);
      return;
    }
    if (await journal.length() > 65536) throw AppFailure('成品還原記錄過大，已保留檔案');
    final document = jsonDecode(await journal.readAsString()) as Map;
    final entries = document['entries'] as List;
    if (document['schema'] != 1 || entries.isEmpty || entries.length > 32) {
      throw AppFailure('成品還原記錄無效');
    }
    final targets = <File>[];
    final seen = <String>{};
    for (final raw in entries) {
      final entry = raw as Map;
      if (entry['existed'] is! bool ||
          entry['target'] is! String ||
          !seen.add(entry['target'] as String)) {
        throw AppFailure('成品還原記錄重複或格式無效');
      }
      targets.add(await _commitTarget(directory, entry['target'] as String));
    }
    final marker = File(path.join(transaction.path, 'committed'));
    final committed =
        await marker.exists() &&
        await marker.length() == 1 &&
        await marker.readAsString() == '1';
    if (!committed) {
      for (var i = entries.length - 1; i >= 0; i--) {
        final target = targets[i];
        final backup = File(path.join(transaction.path, 'old-$i'));
        final staged = File(path.join(transaction.path, 'new-$i'));
        if (await backup.exists()) {
          if (await target.exists()) await target.delete();
          await backup.rename(target.path);
        } else if ((entries[i] as Map)['existed'] == false &&
            !await staged.exists()) {
          if (await target.exists()) await target.delete();
        }
      }
    }
    await transaction.delete(recursive: true);
  }

  Future<void> _recoverMediaCommits(String directory) async {
    final canonical = await Directory(directory).resolveSymbolicLinks();
    await for (final entry in Directory(canonical).list(followLinks: false)) {
      if (entry is Directory &&
          path.basename(entry.path).startsWith('.media-commit-') &&
          path.isWithin(canonical, entry.path)) {
        await _recoverMediaCommit(entry, canonical);
      }
    }
  }

  Future<void> _commitMediaFiles({
    Map<File, File?> files = const {},
    Map<File, String> texts = const {},
  }) async {
    _check();
    final directory = await Directory(root!).resolveSymbolicLinks();
    final transaction = await Directory(directory).createTemp('.media-commit-');
    final entries = <Map<String, Object>>[];
    final targets = <File>[];
    final contents = <File, String>{
      ...texts,
      File(path.join(directory, 'media-library.json')): _mediaContent(),
      File(path.join(directory, 'media-library.last-good.json')):
          _mediaContent(),
    };
    final sources = <File, File?>{
      ...files,
      for (final target in contents.keys) target: null,
    };
    var recorded = false;
    try {
      final seen = <String>{};
      for (final entry in sources.entries) {
        final relative = path.relative(entry.key.path, from: root!);
        if (!seen.add(relative)) throw AppFailure('成品提交位置重複');
        final target = await _commitTarget(directory, relative);
        final i = entries.length;
        final staged = File(path.join(transaction.path, 'new-$i'));
        if (contents.containsKey(entry.key)) {
          await staged.writeAsString(contents[entry.key]!, flush: true);
        } else if (entry.value != null) {
          await entry.value!.rename(staged.path);
        }
        entries.add({'target': relative, 'existed': await target.exists()});
        targets.add(target);
      }
      final journal = File(path.join(transaction.path, 'journal.writing'));
      await journal.writeAsString(
        jsonEncode({'schema': 1, 'entries': entries}),
        flush: true,
      );
      await journal.rename(path.join(transaction.path, 'journal.json'));
      recorded = true;
      for (var i = 0; i < entries.length; i++) {
        _check();
        if (entries[i]['existed'] == true) {
          await targets[i].rename(path.join(transaction.path, 'old-$i'));
        }
        final staged = File(path.join(transaction.path, 'new-$i'));
        if (await staged.exists()) await staged.rename(targets[i].path);
      }
      await File(
        path.join(transaction.path, 'committed'),
      ).writeAsString('1', flush: true);
    } catch (_) {
      final marker = File(path.join(transaction.path, 'committed'));
      final committed =
          await marker.exists() &&
          await marker.length() == 1 &&
          await marker.readAsString() == '1';
      if (recorded) {
        await _recoverMediaCommit(transaction, directory);
      } else {
        await transaction.delete(recursive: true);
      }
      if (committed) return;
      rethrow;
    }
    try {
      await _recoverMediaCommit(transaction, directory);
    } catch (_) {}
  }
}
