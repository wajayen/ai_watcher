import sys, pathlib, re
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('pubspec.yaml')
s = p.read_text(encoding='utf-8')
old = 'version: 0.6.72+60072'
assert s.count(old) == 1
p.write_text(s.replace(old, 'version: 0.6.73+60073'), encoding='utf-8')
print('bumped')
