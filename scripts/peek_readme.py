import pathlib
t = pathlib.Path('README.md').read_text(encoding='utf-8')
print('has_0764:', '0.7.64' in t)
print('has_curver:', '目前功能版本' in t)
print('has_0690:', '0.6.90' in t)
print('has_anchor0680:', '`0.6.80`' in t)
print('len:', len(t))
for i, line in enumerate(t.splitlines()):
    if '目前功能版本' in line or '0.6.80' in line or '0.6.90' in line or '0.7.64' in line:
        print(i+1, repr(line))
