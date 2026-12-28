import pathlib
p = pathlib.Path('lib/lan_controller.dart')
t = p.read_text(encoding='utf-8')
old = """          final backup = await _probeBackupAddresses(remote);
          if (backup != null && !_disposed && connection == remote && receiving) {
            remote.address = backup;"""
new = """          final backup = await _probeBackupAddresses(remote!);
          if (backup != null && !_disposed && connection == remote && receiving) {
            remote!.address = backup;"""
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding='utf-8')
print('null-safety fix applied')
