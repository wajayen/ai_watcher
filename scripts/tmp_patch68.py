import pathlib
p = pathlib.Path('lib/lan_controller.dart')
t = p.read_text(encoding='utf-8')
old = "            remote!.address = backup;"
assert t.count(old) == 1
p.write_text(t.replace(old, "            remote.address = backup;"), encoding='utf-8')
print('removed redundant !')
