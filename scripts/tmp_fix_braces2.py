import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('lib/lan_controller.dart')
lines = p.read_text(encoding='utf-8').splitlines()
out = []
n = 0
for i, line in enumerate(lines):
    if line.strip() == 'if (visible is List)' and i + 1 < len(lines):
        nxt = lines[i + 1]
        indent = line[:len(line) - len(line.lstrip())]
        out.append(indent + 'if (visible is List) {')
        out.append(nxt)
        out.append(indent + '}')
        n += 1
    else:
        out.append(line)
print('改寫行數:', n)
p.write_text('\n'.join(out) + '\n', encoding='utf-8')
