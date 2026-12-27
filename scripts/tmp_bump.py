import pathlib, re, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('pubspec.yaml')
t = p.read_text(encoding='utf-8')
new, n = re.subn(r'(?m)^version: .*$', 'version: 0.6.98+60098', t, count=1)
print('替換次數:', n)
print([l for l in new.splitlines() if l.startswith('version:')])
p.write_text(new, encoding='utf-8')
