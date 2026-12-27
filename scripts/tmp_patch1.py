# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')

def patch(path, old, new, count=1):
    with open(path, 'r', encoding='utf-8') as f:
        text = f.read()
    n = text.count(old)
    assert n == count, f'{path}: anchor count {n} != {count}'
    with open(path, 'w', encoding='utf-8', newline='') as f:
        f.write(text.replace(old, new))
    print(f'OK {path}')

# 1. lan_controller.dart
p = r'lib\lan_controller.dart'
patch(p, "    ..._config(),\n    'mediaCatalog': 3,",
      "    ..._config(),\n    'visibleSources': store.visibleSourceIDs.toList(),\n    'mediaCatalog': 3,")
patch(p, "  bool _syncing = false;",
      "  bool _syncing = false;\n  bool _librarySyncing = false;")
patch(p, "          final remote = _connection(peer, address, data);\n          await _remember(peer, remote.account);",
      "          final remote = _connection(peer, address, data);\n          await _remember(peer, remote.account);\n          try {\n            final visible = data['visibleSources'];\n            if (visible is List) store.applyLanVisibleSources(lanSources(visible));\n          } catch (_) {}")
patch(p, "    connection = reverse;",
      "    connection = reverse;\n    try {\n      final visible = body['visibleSources'];\n      if (visible is List) store.applyLanVisibleSources(lanSources(visible));\n    } catch (_) {}")
patch(p, "        } else if (path == 'media/catalog') {\n          result = await _downloadCatalog(body, remote);",
      "        } else if (path == 'media/catalog') {\n          result = await _downloadCatalog(body, remote);\n        } else if (path == 'covers/fetch') {\n          result = await _native(\n            'coverSyncFetch',\n            {'drama': lanCompactDrama(lanDrama(body['drama']).toJson()).toJson()},\n          );")

# 2. local_store.dart
p = r'lib\local_store.dart'
patch(p, "      await _commit(changes);\n      _notify();\n    });\n  }\n\n  Future<void> setDisplayMode(String value) =>",
      "      await _commit(changes);\n      _notify();\n    });\n  }\n\n  Future<void> applyLanVisibleSources(List<String> ids) {\n    final epoch = _epoch;\n    final filtered = ids.where(allowsSource).toList();\n    if (filtered.isEmpty) return Future.value();\n    return _queue(() async {\n      if (locked || epoch != _epoch) throw StateError('目前使用者已變更，請重試');\n      final changes = <String, Object>{\n        _key('visibleSources'): jsonEncode(filtered),\n      };\n      if (!visibleSourceIDs.contains(_string(_key('source')) ?? '')) {\n        changes[_key('source')] = filtered.firstOrNull ?? '';\n      }\n      await _commit(changes);\n      _notify();\n    });\n  }\n\n  Future<void> setDisplayMode(String value) =>")

# 3. lan_sync.dart hook + peer library sync
p = r'lib\lan_sync.dart'
patch(p, "        }).catchError((Object _) => <String, dynamic>{}),\n      );\n    } catch (failure) {",
      "        }).catchError((Object _) => <String, dynamic>{}),\n      );\n      if (automatic && autoSync && remote.autoSync && !_disposed && connection == remote && !_librarySyncing) {\n        _librarySyncing = true;\n        try {\n          await _syncPeerLibrary(remote);\n        } catch (failure) {\n          syncMessage = '記錄已同步 · 函式庫同步失敗：$failure';\n          error = failure.toString();\n        } finally {\n          _librarySyncing = false;\n        }\n      }\n    } catch (failure) {")
patch(p, "    _notify();\n  }\n",
      "    _notify();\n  }\n\n  Future<void> _syncPeerLibrary(LanConnection remote) async {\n    final epoch = store.profileEpoch;\n    if (remote.mediaCatalog < 2 ||\n        remote.fileTransfer < 1 ||\n        !store.canDownload ||\n        _fileTransferActive ||\n        _fileTransferBatchOwner != null ||\n        _disposed ||\n        connection != remote) {\n      return;\n    }\n    syncMessage = '正在同步對方函式庫（影片與封面）';\n    _notify();\n    var after = '';\n    var snapshot = '';\n    var pages = 0;\n    while (pages < 40) {\n      pages++;\n      final data = await readIndexedDownloads(snapshot: snapshot, after: after);\n      if (_disposed || connection != remote || store.profileEpoch != epoch) return;\n      for (final raw in data['items'] as List? ?? const <Object?>[]) {\n        if (_disposed || connection != remote) break;\n        final row = lanMap(raw);\n        final drama = lanDrama(row['drama']);\n        if (!store.allowsSource(drama.source) || !remote.sources.contains(drama.source)) continue;\n        try {\n          await _syncPeerCover(remote, drama);\n        } catch (_) {}\n        if (intValue(row['count']) > 0) {\n          try {\n            await receiveCompletedSeason(\n              drama,\n              move: false,\n              cancelled: () =>\n                  _disposed || connection != remote || store.profileEpoch != epoch,\n              onProgress: (_) {},\n            );\n          } catch (_) {}\n        }\n      }\n      final next = lanText(data['next'] ?? '', 512, empty: true);\n      snapshot = lanText(data['snapshot'] ?? '', 32, empty: true);\n      if (next.isEmpty) break;\n      after = next;\n    }\n    syncMessage = '雙方記錄已同步';\n    _notify();\n  }\n\n  Future<void> _syncPeerCover(LanConnection remote, Drama drama) async {\n    final result = await _request(\n      'covers/fetch',\n      {'drama': lanCompactDrama(drama).toJson()},\n      timeoutMs: 30000,\n    );\n    if (lanMap(result)['found'] != true) {\n      await repository.cover(drama).catchError((Object _) => '');\n      return;\n    }\n    final encoded = lanText(lanMap(result)['data'] ?? '', 760000, empty: true);\n    if (encoded.isEmpty) return;\n    await _native('coverSyncInstall', {\n      'drama': lanCompactDrama(drama).toJson(),\n      'coverData': encoded,\n    });\n  }\n")
print('dart done')
