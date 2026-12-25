# -*- coding: utf-8 -*-
import io

def patch(path, pairs):
    with io.open(path, 'r', encoding='utf-8', newline='') as f:
        text = f.read()
    for old, new in pairs:
        hits = [(v, text.count(v)) for v in (old.replace('\n', '\r\n'), old)]
        match = [v for v, c in hits if c == 1]
        if len(match) != 1:
            raise SystemExit('%s: anchor counts=%s for %r' % (path, [c for _, c in hits], old[:60]))
        text = text.replace(match[0], new.replace('\n', '\r\n') if '\r\n' in text else new)
    with io.open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text)
    print('patched', path)

patch('native/core/app_downloads.go', [
    ('''\tFolder             string      `json:"folder,omitempty"`
''',
     '''\tFolder             string      `json:"folder,omitempty"`
\tFile               string      `json:"file,omitempty"`
'''),
    ('''\t\t\tjob.LANPending = record.LANTransfer
''',
     '''\t\t\tjob.LANPending = record.LANTransfer
\t\t\tjob.File = record.File
'''),
])

patch('lib/models.dart', [
    ('''    this.archived = false,
  });''',
     '''    this.archived = false,
    this.file = '',
  });'''),
    ('''  final bool archived;''',
     '''  final bool archived;
  final String file;'''),
    ('''    archived: archived,
  );''',
     '''    archived: archived,
    file: file,
  );'''),
    ('''    archived: value['archived'] == true,
  );''',
     '''    archived: value['archived'] == true,
    file: value['file'] as String? ?? '',
  );'''),
])

patch('lib/media_library.dart', [
    ('''import 'package:crypto/crypto.dart';
''',
     '''import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
'''),
])

patch('lib/media_exports.dart', [
    ('''    return folder;
  }
''',
     '''    return folder;
  }

  Future<String> packSeasonZip(Drama drama, List<DownloadJob> jobs) =>
      _task('打包『' + drama.title + '』全季 ZIP', (temporary) async {
        final sorted = jobs
            .where((job) => job.completed && job.file.isNotEmpty)
            .toList()
          ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
        if (sorted.isEmpty) {
          throw const AppFailure('沒有可用的已完成集數檔案可供打包');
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
          final entry = '第' +
              job.episode.number.toString().padLeft(3, '0') +
              '集' +
              path.extension(source.path);
          await encoder.addFile(source, entry);
          packed++;
          progress = packed / sorted.length;
          notifyListeners();
        }
        await encoder.close();
        if (packed == 0) throw const AppFailure('所有集數檔案皆缺失，無法打包');
        return path.join(show, '全季.zip');
      });
'''),
])

patch('lib/downloads_screen.dart', [
    ('''            case 'merge':
              await _mergeCompletedDramas();
''',
     '''            case 'merge':
              await _mergeCompletedDramas();
            case 'zip':
              await _zipSeason();
'''),
    ('''          PopupMenuItem(value: 'merge', child: Text('同劇集合並')),
''',
     '''          PopupMenuItem(value: 'merge', child: Text('同劇集合並')),
          PopupMenuItem(value: 'zip', child: Text('打包全季 ZIP')),
'''),
    ('''  Future<void> _batch(String command, Iterable<DownloadJob> source) async {''',
     '''  Future<void> _zipSeason() async {
    if (_busy || !_allowed) return;
    final groups = <String, List<DownloadJob>>{};
    for (final job in _jobs.where(
        (job) => job.completed && job.file.isNotEmpty)) {
      groups.putIfAbsent(job.drama.id, () => []).add(job);
    }
    final multi = groups.values.where((group) => group.length >= 2).toList();
    if (multi.isEmpty) {
      _message('沒有可打包全季的劇集（每部至少需兩集完成且有本機檔案）');
      return;
    }
    if (multi.length > 50) {
      _message('一次最多打包 50 部劇，目前符合條件 ' + multi.length.toString() + ' 部');
      return;
    }
    setState(() => _busy = true);
    final library =
        MediaLibrary.current ?? MediaLibrary(widget.repository, widget.store);
    final created = library != MediaLibrary.current;
    final paths = <String>[];
    try {
      for (final group in multi) {
        final sorted = group
          ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
        paths.add(await library.packSeasonZip(sorted.first.drama, sorted));
      }
      if (!mounted || !_allowed) return;
      _message('已打包 ' + paths.length.toString() + ' 部全季 ZIP：' + paths.take(3).join(' · '));
    } catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (created) library.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _batch(String command, Iterable<DownloadJob> source) async {'''),
])
print('OK')
