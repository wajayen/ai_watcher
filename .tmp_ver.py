import pathlib
p = pathlib.Path('pubspec.yaml')
s = p.read_bytes().decode('utf-8')
old = 'version: 0.6.79+60079'
assert s.count(old) == 1
p.write_bytes(s.replace(old, 'version: 0.6.80+60080').encode('utf-8'))
print('bumped to 0.6.80')
