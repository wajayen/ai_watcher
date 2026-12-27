import sys, pathlib, re
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('pubspec.yaml')
s = p.read_text(encoding='utf-8')
new, n = re.subn(r'(?m)^version: .*$'.replace('(?m)','(?m)') , 'version: 0.6.97+60097', s)
if n != 1:
    raise SystemExit(f'version substitution failed: n={n}')
p.write_text(new, encoding='utf-8')
print('pubspec -> 0.6.97+60097')
