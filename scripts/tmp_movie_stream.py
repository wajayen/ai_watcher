import io, sys, os
sys.stdout.reconfigure(encoding='utf-8')

ROOT = r'C:\ai\code\ai_watcher'

def read(p):
    with io.open(os.path.join(ROOT, p), encoding='utf-8') as f:
        return f.read()

def write(p, s):
    with io.open(os.path.join(ROOT, p), 'w', encoding='utf-8', newline='') as f:
        f.write(s)

fails = []

def sub_once(path, old, new):
    s = read(path)
    n = s.count(old)
    if n != 1:
        fails.append(f'{path}: 錨點命中 {n} 次 -> {old[:70]!r}')
        return
    write(path, s.replace(old, new))

def line_after(path, lineno, indent_from=None):
    s = read(path).split('\n')
    idx = lineno - 1
    target = s[idx]
    pad = target[:len(target) - len(target.lstrip())]
    s.insert(idx + 1, pad + indent_from)
    write(path, '\n'.join(s))

def add_import(path):
    s = read(path)
    imports = [l for l in s.split('\n') if l.startswith("import '") and not l.startswith("import 'package:")]
    if not imports:
        fails.append(f'{path}: 無專案 import')
        return
    lines = s.split('\n')
    keys = sorted([l.strip() for l in imports])
    pos = next(i for i, l in enumerate(lines) if l.strip() == "import 'movie_stream.dart';") if "import 'movie_stream.dart';" in lines else None
    if pos is not None:
        return
    newkey = "import 'movie_stream.dart';"
    idx = None
    for i, l in enumerate(lines):
        if l.strip().startswith("import '") and l.strip() > newkey:
            idx = i
            break
    if idx is None:
        for i in range(len(lines) - 1, -1, -1):
            if lines[i].startswith("import '"):
                idx = i
                break
    lines.insert(idx + 1, newkey)
    write(path, '\n'.join(lines))

MOVIE = r'''/// 電影類站源把同一部電影的多條播放線路當分集回傳，顯示層改用「分流N」而不是第 N 集。
bool isMovieCategory(String category) {
  final name = category.trim();
  if (name.isEmpty) return false;
  if (name.contains('電影')) return true;
  return name.length <= 6 && name.endsWith('片');
}

String episodeStreamLabel(String category, int number) =>
    isMovieCategory(category) ? '分流$number' : '第 $number 集';

String episodeStreamRange(String category, int first, int last) =>
    isMovieCategory(category) ? '分流$first–$last' : '第 $first–$last 集';
'''
write('lib/movie_stream.dart', MOVIE)

# detail_screen.dart
sub_once('lib/detail_screen.dart',
    "? '繼續播放 · 第 ${episodes[resumeIndex].number} 集'",
    "? '繼續播放 · ${episodeStreamLabel(drama.category, episodes[resumeIndex].number)}'")
line_after('lib/detail_screen.dart', 442, 'category: drama.category,')
line_after('lib/detail_screen.dart', 474, 'category: drama.category,')
line_after('lib/detail_screen.dart', 503, 'category: drama.category,')
add_import('lib/detail_screen.dart')

# episode_browser.dart
sub_once('lib/episode_browser.dart', "    this.title = '選集',\n  });", "    this.title = '選集',\n    this.category = '',\n  });")
sub_once('lib/episode_browser.dart', '  final String title;', '  final String title;\n  final String category;')
sub_once('lib/episode_browser.dart', "                tooltip: '跳轉集數',", "                tooltip: isMovieCategory(category)\n                    ? '跳轉分流'\n                    : '跳轉集數',")
sub_once('lib/episode_browser.dart',
    "              setState(() => error = '找不到這一集，請輸入已存在的集數');",
    "              setState(() => error = isMovieCategory(category)\n                    ? '找不到這個分流，請輸入已存在的分流號'\n                    : '找不到這一集，請輸入已存在的集數');")
sub_once('lib/episode_browser.dart', "            title: const Text('跳轉至指定集數'),",
    "            title: Text(isMovieCategory(category)\n                ? '跳轉至指定分流'\n                : '跳轉至指定集數'),")
sub_once('lib/episode_browser.dart', "              decoration: InputDecoration(labelText: '集數', errorText: error),",
    "              decoration: InputDecoration(\n                labelText: isMovieCategory(category) ? '分流' : '集數',\n                errorText: error,\n              ),")
sub_once('lib/episode_browser.dart',
    "'第 ${episodes[i * episodePageSize].number}–${episodes[min((i + 1) * episodePageSize, episodes.length) - 1].number} 集',",
    "'${episodeStreamRange(category, episodes[i * episodePageSize].number, episodes[min((i + 1) * episodePageSize, episodes.length) - 1].number)}',")
sub_once('lib/episode_browser.dart', '                    vip: episode.vip,', '                    vip: episode.vip,\n                    category: widget.category,')
add_import('lib/episode_browser.dart')

# remote_widgets.dart
sub_once('lib/remote_widgets.dart', '    this.vip = false,', '    this.vip = false,\n    this.category = \'\',')
sub_once('lib/remote_widgets.dart', '  final bool vip;', '  final bool vip;\n  final String category;')
sub_once('lib/remote_widgets.dart', "    label: '第 $number 集${vip ? '，VIP 試看' : ''}',",
    "    label: '${episodeStreamLabel(category, number)}${vip ? '，VIP 試看' : ''}',")
add_import('lib/remote_widgets.dart')

# download_picker.dart
sub_once('lib/download_picker.dart', '                    episodes: episodes,', '                    episodes: episodes,\n                    category: widget.detail.drama.category,')
add_import('lib/download_picker.dart')

# player_menu.dart
sub_once('lib/player_menu.dart', "    this.keyPrefix = 'play-episode',\n  });", "    this.keyPrefix = 'play-episode',\n    this.category = '',\n  });")
sub_once('lib/player_menu.dart', '  final String keyPrefix;', '  final String keyPrefix;\n  final String category;')
sub_once('lib/player_menu.dart', '    episodes: episodes,\n    currentNumber: episodes.isEmpty', '    episodes: episodes,\n    category: category,\n    currentNumber: episodes.isEmpty')
add_import('lib/player_menu.dart')

# player_screen.dart
sub_once('lib/player_screen.dart', "    if (next < 0) return '已是第一集';",
    "    if (next < 0) {\n      return isMovieCategory(widget.detail.drama.category)\n          ? '已是第一分流'\n          : '已是第一集';\n    }")
sub_once('lib/player_screen.dart', "    return '第 ${widget.detail.episodes[next].number} 集';",
    "    return episodeStreamLabel(\n      widget.detail.drama.category,\n      widget.detail.episodes[next].number,\n    );")
sub_once('lib/player_screen.dart', "'${widget.detail.drama.title} · 第 ${widget.detail.episodes[_index].number} 集',",
    "'${widget.detail.drama.title} · ${episodeStreamLabel(widget.detail.drama.category, widget.detail.episodes[_index].number)}',")
sub_once('lib/player_screen.dart', '          episodes: widget.detail.episodes,', '          episodes: widget.detail.episodes,\n          category: widget.detail.drama.category,')
sub_once('lib/player_screen.dart', "'${widget.detail.drama.title} · 第 ${widget.detail.episodes[_index].number} 集${_plan?.local == true ? ' · 本機' : ''}${widget.detail.episodes[_index].vip ? ' · VIP 試看' : ''}${(_plan?.routeIndex ?? 0) > 0 ? ' · 線路 ${_plan!.routeIndex + 1}' : ''}';",
    "'${widget.detail.drama.title} · ${episodeStreamLabel(widget.detail.drama.category, widget.detail.episodes[_index].number)}${_plan?.local == true ? ' · 本機' : ''}${widget.detail.episodes[_index].vip ? ' · VIP 試看' : ''}${(_plan?.routeIndex ?? 0) > 0 ? ' · 線路 ${_plan!.routeIndex + 1}' : ''}';")
sub_once('lib/player_screen.dart', "'第 ${episode.number} 集 ▾',",
    "'${episodeStreamLabel(widget.detail.drama.category, episode.number)} ▾',")
sub_once('lib/player_screen.dart', '      episodes: widget.detail.episodes,\n      currentIndex: _index,', '      episodes: widget.detail.episodes,\n      category: widget.detail.drama.category,\n      currentIndex: _index,')
add_import('lib/player_screen.dart')

# television_controls.dart
sub_once('lib/television_controls.dart', '    required this.currentIndex,\n  });', '    required this.currentIndex,\n    this.category = \'\',\n  });')
sub_once('lib/television_controls.dart', '  final int currentIndex;', '  final int currentIndex;\n  final String category;')
sub_once('lib/television_controls.dart', '              vip: episodes[index].vip,', '              vip: episodes[index].vip,\n              category: category,')
add_import('lib/television_controls.dart')

# downloads_screen.dart
sub_once('lib/downloads_screen.dart', "title: Text('${job.drama.title} · 第 ${job.episode.number} 集'),",
    "title: Text('${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number)}'),")
sub_once('lib/downloads_screen.dart', "'${job.drama.title} · 第 ${job.episode.number} 集 · ${job.stateLabel}',",
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number)} · ${job.stateLabel}',")
sub_once('lib/downloads_screen.dart', "'第 ${job.episode.number} 集${job.episode.vip ? ' · VIP' : ''}',",
    "'${episodeStreamLabel(job.drama.category, job.episode.number)}${job.episode.vip ? ' · VIP' : ''}',")
add_import('lib/downloads_screen.dart')

# lan panels / transfer / playback / conflicts
sub_once('lib/lan_downloads_panel.dart', "title: Text('第 ${job.episode.number} 集'),",
    "title: Text(episodeStreamLabel(job.drama.category, job.episode.number)),")
add_import('lib/lan_downloads_panel.dart')
sub_once('lib/lan_file_transfer_button.dart', "'${job.drama.title} · 第 ${job.episode.number} 集\\n${move ?",
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number)}\\n${move ?")
sub_once('lib/lan_file_transfer_button.dart', "'${widget.job.drama.title} · 第 ${widget.job.episode.number} 集'",
    "'${widget.job.drama.title} · ${episodeStreamLabel(widget.job.drama.category, widget.job.episode.number)}'")
add_import('lib/lan_file_transfer_button.dart')
sub_once('lib/lan_indexed_downloads_panel.dart', "title: Text('第 ${job.episode.number} 集'),",
    "title: Text(episodeStreamLabel(title.drama.category, job.episode.number)),")
add_import('lib/lan_indexed_downloads_panel.dart')
sub_once('lib/lan_playback.dart', "'title': '第 ${pending.intent.episode} 集',",
    "'title': episodeStreamLabel(pending.intent.drama.category, pending.intent.episode),")
add_import('lib/lan_playback.dart')
sub_once('lib/lan_conflicts_screen.dart', '  String _value(String field, Object? value) {', '  String _value(String field, Object? value, String category) {')
sub_once('lib/lan_conflicts_screen.dart', "    return '第 ${row['episode']} 集 · ${formatPosition((row['position'] as num).toDouble())}';",
    "    final number = row['episode'];\n    final label = number is num\n        ? episodeStreamLabel(category, number.toInt())\n        : '第 $number 集';\n    return '$label · ${formatPosition((row['position'] as num).toDouble())}';")
sub_once('lib/lan_conflicts_screen.dart', '_value(field.key, candidate.value),', '_value(field.key, candidate.value, record.drama.category),')
add_import('lib/lan_conflicts_screen.dart')
sub_once('lib/lan_season_transfer_button.dart', "'第 ${job.episode.number} 集 · ${progress!.fileBytes",
    "'${episodeStreamLabel(widget.drama.category, job.episode.number)} · ${progress!.fileBytes")
sub_once('lib/lan_season_transfer_button.dart', "title: Text('第 ${entry.job.episode.number} 集 · $label'),",
    "title: Text('${episodeStreamLabel(entry.job.drama.category, entry.job.episode.number)} · $label'),")
add_import('lib/lan_season_transfer_button.dart')
sub_once('lib/cast_playback_coordinator.dart', "title: '${drama.title} · 第 ${episode.number} 集',",
    "title: '${drama.title} · ${episodeStreamLabel(drama.category, episode.number)}',")
add_import('lib/cast_playback_coordinator.dart')
sub_once('lib/saved_library.dart', ": '第 ${watched.episode} 集 · ${formatPosition(watched.position)}',",
    ": '${episodeStreamLabel(drama.category, watched.episode)} · ${formatPosition(watched.position)}',")
sub_once('lib/saved_library.dart', "'第 ${resume.episode} 集 · ${formatPosition(resume.position)}',",
    "'${episodeStreamLabel(resume.drama.category, resume.episode)} · ${formatPosition(resume.position)}',")
add_import('lib/saved_library.dart')
sub_once('lib/local_media_screen.dart', "'title': item.merged ? '合併影片' : '第 ${item.episodes.first} 集',",
    "'title': item.merged\n          ? '合併影片'\n          : episodeStreamLabel(item.drama.category, item.episodes.first),")
sub_once('lib/local_media_screen.dart', "? '特别篇 ${item.specialNumber} · 第 ${item.episodes.first}–${item.episodes.last} 集'",
    "? '特别篇 ${item.specialNumber} · ${episodeStreamRange(item.drama.category, item.episodes.first, item.episodes.last)}'")
sub_once('lib/local_media_screen.dart', ": '第 ${item.episodes.first} 集'} · ${storageSize(item.bytes)}',",
    ": episodeStreamLabel(item.drama.category, item.episodes.first)} · ${storageSize(item.bytes)}',")
add_import('lib/local_media_screen.dart')

print('FAILS:')
for f in fails:
    print(' - ' + f)
print('done, fails=%d' % len(fails))
