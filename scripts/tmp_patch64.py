import pathlib
p = pathlib.Path('lib/lan_sync.dart')
t = p.read_text(encoding='utf-8')
old = """      for (final raw in data['items'] as List? ?? const <Object?>[]) {
        if (_disposed || connection != remote) break;
        if (DateTime.now().isAfter(deadline)) {
          syncMessage = '函式庫同步已中止（超過 12 分鐘），下次同步會續傳';
          _notify();
          return;
        }
        final row = lanMap(raw);
        final drama = lanDrama(row['drama']);
        if (!store.allowsSource(drama.source) ||
            !remote.sources.contains(drama.source)) {
          continue;
        }
        try {
          await _syncPeerCover(remote, drama);
        } catch (_) {
          coverFailures++;
        }
        if (intValue(row['count']) > 0) {
          try {
            await receiveCompletedSeason(
              drama,
              move: false,
              cancelled: () =>
                  _disposed ||
                  connection != remote ||
                  store.profileEpoch != epoch,
              onProgress: (_) {},
            ).timeout(const Duration(minutes: 4));
          } catch (_) {
            seasonFailures++;
          }
        }
      }
"""
new = """      final rows = (data['items'] as List? ?? const <Object?>[])
          .map(lanMap)
          .toList();
      var index = 0;
      while (index < rows.length) {
        if (_disposed || connection != remote) break;
        if (DateTime.now().isAfter(deadline)) {
          syncMessage = '函式庫同步已中止（超過 12 分鐘），下次同步會續傳';
          _notify();
          return;
        }
        final batch = rows.sublist(index, min(index + 2, rows.length));
        index += batch.length;
        final results = await Future.wait(
          batch.map((row) => _syncPeerRow(remote, row, epoch)),
        );
        for (final result in results) {
          if (result.$1) coverFailures++;
          if (result.$2) seasonFailures++;
        }
      }
"""
assert t.count(old) == 1
t = t.replace(old, new)

anchor = """  Future<void> _syncPeerCover(LanConnection remote, Drama drama) async {"""
newfn = """  Future<(bool, bool)> _syncPeerRow(
    LanConnection remote,
    Map<String, dynamic> row,
    int epoch,
  ) async {
    final drama = lanDrama(row['drama']);
    if (!store.allowsSource(drama.source) ||
        !remote.sources.contains(drama.source)) {
      return (false, false);
    }
    var coverFailed = false;
    try {
      await _syncPeerCover(remote, drama);
    } catch (_) {
      coverFailed = true;
    }
    if (intValue(row['count']) <= 0) return (coverFailed, false);
    final cancelled = () =>
        _disposed || connection != remote || store.profileEpoch != epoch;
    var seasonFailed = false;
    for (var attempt = 0; attempt < 2 && !seasonFailed; attempt++) {
      if (cancelled()) return (coverFailed, seasonFailed);
      try {
        await receiveCompletedSeason(
          drama,
          move: false,
          cancelled: cancelled,
          onProgress: (_) {},
        ).timeout(const Duration(minutes: 4));
        break;
      } catch (_) {
        seasonFailed = attempt == 1;
      }
    }
    return (coverFailed, seasonFailed);
  }

"""
assert t.count(anchor) == 1
t = t.replace(anchor, newfn + anchor)
p.write_text(t, encoding='utf-8')
print('patched lan_sync.dart parallel peer library sync')
