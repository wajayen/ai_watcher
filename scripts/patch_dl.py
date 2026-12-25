# -*- coding: utf-8 -*-
import io

TONG_JU = '\u540c\u5287\u96c6\u5408\u4f75'          # tong-ju ji-he-bing
DA_BAO_QUAN_JI = '\u6253\u5305\u5168\u5b63'        # da-bao quan-ji

def patch(path, pairs):
    with io.open(path, 'r', encoding='utf-8', newline='') as f:
        text = f.read()
    for old, new in pairs:
        variants = [old.replace('\n', '\r\n'), old]
        seen = set(); uniq = []
        for v in variants:
            if v not in seen:
                seen.add(v); uniq.append(v)
        hits = [(v, text.count(v)) for v in uniq]
        match = [v for v, c in hits if c == 1]
        if len(match) != 1:
            raise SystemExit('%s: counts=%s anchor=%r' % (path, [c for _, c in hits], old[:70]))
        text = text.replace(match[0], new.replace('\n', '\r\n') if '\r\n' in text else new)
    with io.open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text)
    print('patched', path)

patch('lib/downloads_screen.dart', [
    ('''            case 'merge':
              await _mergeCompletedDramas();
''',
     '''            case 'merge':
              await _mergeCompletedDramas();
            case 'zip':
              await _zipSeason();
'''),
    ('''          PopupMenuItem(value: 'merge', child: Text('TONGJU')),
'''.replace('TONGJU', TONG_JU),
     '''          PopupMenuItem(value: 'merge', child: Text('TONGJU')),
          PopupMenuItem(value: 'zip', child: Text('DABAOQUANJI ZIP')),
'''.replace('TONGJU', TONG_JU).replace('DABAOQUANJI', DA_BAO_QUAN_JI)),
    ('''  Future<void> _batch(String command, Iterable<DownloadJob> source) async {''',
     ('''  Future<void> _zipSeason() async {
    if (_busy || !_allowed) return;
    final groups = <String, List<DownloadJob>>{};
    for (final job in _jobs.where(
        (job) => job.completed && job.file.isNotEmpty)) {
      groups.putIfAbsent(job.drama.id, () => []).add(job);
    }
    final multi = groups.values.where((group) => group.length >= 2).toList();
    if (multi.isEmpty) {
      _message('\u6c92\u6709\u53ef\u6253\u5305\u5168\u5b63\u7684\u5287\u96c6\uff08\u6bcf\u90e8\u81f3\u5c11\u9700\u5169\u96c6\u5b8c\u6210\u4e14\u6709\u672c\u6a5f\u6a94\u6848\uff09');
      return;
    }
    if (multi.length > 50) {
      _message('\u4e00\u6b21\u6700\u591a\u6253\u5305 50 \u90e8\u5287\uff0c\u76ee\u524d\u7b26\u5408\u689d\u4ef6 ' + multi.length.toString() + ' \u90e8');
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
      _message('\u5df2\u6253\u5305 ' + paths.length.toString() + ' \u90e8\u5168\u5b63 ZIP\uff1a' + paths.take(3).join(' \u00b7 '));
    } catch (error) {
      if (mounted) _message(error.toString());
    } finally {
      if (created) library.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _batch(String command, Iterable<DownloadJob> source) async {'''),
)])
print('OK')
