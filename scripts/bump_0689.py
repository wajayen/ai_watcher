import pathlib
p = pathlib.Path('pubspec.yaml')
s = p.read_text(encoding='utf-8')
old = 'version: 0.6.88+60088'
assert s.count(old) == 1
p.write_text(s.replace(old, 'version: 0.6.89+60089'), encoding='utf-8')
print('bumped to 0.6.89')
