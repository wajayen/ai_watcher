import io, sys, os
sys.stdout.reconfigure(encoding='utf-8')
ROOT = r'C:\ai\code\ai_watcher'

def read(p):
    with io.open(os.path.join(ROOT, p), encoding='utf-8') as f:
        return f.read()

def write(p, s):
    with io.open(os.path.join(ROOT, p), 'w', encoding='utf-8', newline='') as f:
        f.write(s)

def line_after(path, lineno, text):
    lines = read(path).split('\n')
    target = lines[lineno - 1]
    pad = target[:len(target) - len(target.lstrip())]
    lines.insert(lineno, pad + text)
    write(path, '\n'.join(lines))

line_after('lib/episode_browser.dart', 165, "    this.category = '',")
line_after('lib/episode_browser.dart', 172, '  final String category;')
line_after('lib/player_screen.dart', 1395, '          category: widget.detail.drama.category,')

# lan_playback.dart 是 part of lan_controller.dart，import 要加在上層
s = read('lib/lan_controller.dart')
lines = s.split('\n')
if "import 'movie_stream.dart';" not in lines:
    project = [l.strip() for l in lines if l.startswith("import '") and not l.startswith("import 'package:")]
    newkey = "import 'movie_stream.dart';"
    idx = None
    for i, l in enumerate(lines):
        st = l.strip()
        if st.startswith("import '") and st > newkey:
            idx = i
            break
    if idx is None:
        for i in range(len(lines) - 1, -1, -1):
            if lines[i].startswith("import '"):
                idx = i
                break
    lines.insert(idx + 1, newkey)
    write('lib/lan_controller.dart', '\n'.join(lines))
    print('lan_controller import added')
else:
    print('lan_controller already has import')
print('ok')
