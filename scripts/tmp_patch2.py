# -*- coding: utf-8 -*-
import sys
sys.stdout.reconfigure(encoding='utf-8')

def patch(path, old, new, count=1):
    with open(path, 'r', encoding='utf-8') as f:
        text = f.read()
    n = text.count(old)
    assert n == count, f'{path}: anchor count {n} != {count}'
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text.replace(old, new))
    print(f'OK {path}')

p = r'lib\lan_sync.dart'
patch(p, "      rethrow;\n    }\n    _notify();\n  }\n",
      "      rethrow;\n    }\n    _notify();\n  }\n\n  Future<void> _syncPeerLibrary(LanConnection remote) async {\n    final epoch = store.profileEpoch;\n    if (remote.mediaCatalog < 2 ||\n        remote.fileTransfer < 1 ||\n        !store.canDownload ||\n        _fileTransferActive ||\n        _fileTransferBatchOwner != null ||\n        _disposed ||\n        connection != remote) {\n      return;\n    }\n    syncMessage = '正在同步對方函式庫（影片與封面）';\n    _notify();\n    var after = '';\n    var snapshot = '';\n    var pages = 0;\n    while (pages < 40) {\n      pages++;\n      final data = await readIndexedDownloads(snapshot: snapshot, after: after);\n      if (_disposed || connection != remote || store.profileEpoch != epoch) return;\n      for (final raw in data['items'] as List? ?? const <Object?>[]) {\n        if (_disposed || connection != remote) break;\n        final row = lanMap(raw);\n        final drama = lanDrama(row['drama']);\n        if (!store.allowsSource(drama.source) || !remote.sources.contains(drama.source)) continue;\n        try {\n          await _syncPeerCover(remote, drama);\n        } catch (_) {}\n        if (intValue(row['count']) > 0) {\n          try {\n            await receiveCompletedSeason(\n              drama,\n              move: false,\n              cancelled: () =>\n                  _disposed || connection != remote || store.profileEpoch != epoch,\n              onProgress: (_) {},\n            );\n          } catch (_) {}\n        }\n      }\n      final next = lanText(data['next'] ?? '', 512, empty: true);\n      snapshot = lanText(data['snapshot'] ?? '', 32, empty: true);\n      if (next.isEmpty) break;\n      after = next;\n    }\n    syncMessage = '雙方記錄已同步';\n    _notify();\n  }\n\n  Future<void> _syncPeerCover(LanConnection remote, Drama drama) async {\n    final result = await _request(\n      'covers/fetch',\n      {'drama': lanCompactDrama(drama).toJson()},\n      timeoutMs: 30000,\n    );\n    if (lanMap(result)['found'] != true) {\n      await repository.cover(drama).catchError((Object _) => '');\n      return;\n    }\n    final encoded = lanText(lanMap(result)['data'] ?? '', 760000, empty: true);\n    if (encoded.isEmpty) return;\n    await _native('coverSyncInstall', {\n      'drama': lanCompactDrama(drama).toJson(),\n      'coverData': encoded,\n    });\n  }\n")
print('lan_sync tail done')
