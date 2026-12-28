import pathlib, re
p = pathlib.Path('pubspec.yaml')
t = p.read_text(encoding='utf-8')
t = re.sub(r'^version: .*$', 'version: 0.7.09+70009', t, count=1, flags=re.M)
p.write_text(t, encoding='utf-8')
print(re.search(r'^version: .*$', t, flags=re.M).group(0))
