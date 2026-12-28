import pathlib
p = pathlib.Path('lib/lan_sync.dart')
t = p.read_text(encoding='utf-8')
old = """      final base = lanText(summary['base'], 64);
      if (remoteBase.isNotEmpty && remoteBase != base) {
        throw StateError('對方記錄已更新，請重新同步');
      }
"""
new = """      final base = lanText(summary['base'], 64);
      if (remoteBase.isNotEmpty && remoteBase != base) {
        if (summaryPages >= 12) {
          throw StateError('對方記錄在比對期間持續更新，請稍後重新同步');
        }
        syncMessage = '對方記錄已更新，重新比對';
        _notify();
        offset = 0;
        remoteBase = '';
        remoteSkipped = 0;
        hashes.clear();
        summaryPages = 0;
        continue;
      }
"""
assert t.count(old) == 1
t = t.replace(old, new)
p.write_text(t, encoding='utf-8')
print('patched lan_sync.dart remoteBase rebind')
