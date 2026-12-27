import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('lib/lan_controller.dart')
lines = p.read_text(encoding='utf-8').splitlines()
out = []
target = 'if (visible is List) store.applyLanVisibleSources(lanSources(visible).toList());'
n = 0
for line in lines:
    idx = line.find(target)
    if idx >= 0:
        indent = line[:idx]
        out.append(indent + 'if (visible is List) {')
        out.append(indent + '  store.applyLanVisibleSources(lanSources(visible).toList());')
        out.append(indent + '}')
        n += 1
    else:
        out.append(line)
print('改寫行數:', n)
p.write_text('\n'.join(out) + '\n', encoding='utf-8')
