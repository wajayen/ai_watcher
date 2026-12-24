import pathlib, re, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('pubspec.yaml')
s = p.read_bytes().decode('utf-8')
old = 'version: 0.6.78+60078'
new = 'version: 0.6.79+60079'
assert s.count(old) == 1
p.write_bytes(s.replace(old, new).encode('utf-8'))
print('pubspec bumped')
