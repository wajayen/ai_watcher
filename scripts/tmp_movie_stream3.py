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

# EpisodeRangeBar 需要 category 欄位（detail_screen 會傳入）
line_after('lib/episode_browser.dart', 19, "    this.category = '',")
line_after('lib/episode_browser.dart', 26, '  final String category;')

s = read('lib/episode_browser.dart')
old = "'${episodeStreamRange(category, episodes[i * episodePageSize].number, episodes[min((i + 1) * episodePageSize, episodes.length) - 1].number)}',"
new = "episodeStreamRange(\n                              category,\n                              episodes[i * episodePageSize].number,\n                              episodes[min((i + 1) * episodePageSize, episodes.length) - 1].number,\n                            ),"
if s.count(old) != 1:
    print('FAIL: 插值錨點命中 %d' % s.count(old))
else:
    write('lib/episode_browser.dart', s.replace(old, new))

for p in ['lib/download_picker.dart', 'lib/player_menu.dart', 'lib/television_controls.dart']:
    t = read(p)
    if "import 'movie_stream.dart';\n" in t:
        write(p, t.replace("import 'movie_stream.dart';\n", '', 1))
        print('removed import from ' + p)
    else:
        print('no import in ' + p)
print('ok')
