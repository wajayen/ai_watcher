import sys, pathlib
p = pathlib.Path('lib/lan_sync.dart')
t = p.read_text(encoding='utf-8')
def rep(old, new):
    global t
    assert t.count(old) == 1, 'anchor not unique: ' + old[:60]
    t = t.replace(old, new)
rep("    syncMessage = '正在同步對方函式庫（影片與封面）';\n    _notify();",
    "    syncMessage = '正在同步對方函式庫（影片與封面）';\n    final deadline = DateTime.now().add(const Duration(minutes: 12));\n    _notify();")
rep("      pages++;\n      final data = await readIndexedDownloads(snapshot: snapshot, after: after);\n      if (_disposed || connection != remote || store.profileEpoch != epoch) {\n        return;\n      }",
    "      pages++;\n      if (DateTime.now().isAfter(deadline)) {\n        syncMessage = '函式庫同步已中止（超過 12 分鐘），下次同步會續傳';\n        _notify();\n        return;\n      }\n      syncMessage = '正在同步對方函式庫（第 $pages / 40 頁）';\n      _notify();\n      final data = await readIndexedDownloads(snapshot: snapshot, after: after);\n      if (_disposed || connection != remote || store.profileEpoch != epoch) {\n        if (connection != remote) {\n          syncMessage = '函式庫同步已中止：與對方連線中斷';\n          _notify();\n        }\n        return;\n      }")
rep("        if (intValue(row['count']) > 0) {\n          try {\n            await receiveCompletedSeason(\n              drama,\n              move: false,\n              cancelled: () =>\n                  _disposed ||\n                  connection != remote ||\n                  store.profileEpoch != epoch,\n              onProgress: (_) {},\n            );\n          } catch (_) {}\n        }",
    "        if (intValue(row['count']) > 0) {\n          try {\n            await receiveCompletedSeason(\n              drama,\n              move: false,\n              cancelled: () =>\n                  _disposed ||\n                  connection != remote ||\n                  store.profileEpoch != epoch,\n              onProgress: (_) {},\n            ).timeout(const Duration(minutes: 4));\n          } catch (_) {}\n        }")
rep("      final next = lanText(data['next'] ?? '', 512, empty: true);",
    "      if (connection != remote && !_disposed) {\n        syncMessage = '函式庫同步已中止：與對方連線中斷';\n        _notify();\n        return;\n      }\n      final next = lanText(data['next'] ?? '', 512, empty: true);")
p.write_text(t, encoding='utf-8')
sys.stdout.buffer.write(b'patched ok\n')
