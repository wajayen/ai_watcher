# -*- coding: utf-8 -*-
import io, sys

def load(p):
    with io.open(p, encoding='utf-8') as f:
        return f.read()

def save(p, t):
    with io.open(p, 'w', encoding='utf-8', newline='') as f:
        f.write(t)

def rep(p, old, new, count=1):
    t = load(p)
    n = t.count(old)
    assert n == count, (p, old[:60], n, count)
    save(p, t.replace(old, new))
    print('OK', p, count)

MOV = "isMovieDrama(widget.detail.drama)"

# detail_screen.dart
rep('lib/detail_screen.dart',
    "          content: Text(added == 0 ? '所選集數已在下載列表中' : '已加入 $added 集，已有工作會自動略過'),",
    "          content: Text(isMovieDrama(detail.drama) ? (added == 0 ? '所選分流已在下載列表中' : '已加入 $added 條分流，已有工作會自動略過') : (added == 0 ? '所選集數已在下載列表中' : '已加入 $added 集，已有工作會自動略過')),")
rep('lib/detail_screen.dart',
    "            added == 0 ? '整季集數已在下載列表中' : '整季已加入 $added 集（上限 500），已有工作會自動略過',",
    "            isMovieDrama(detail.drama)\n                ? (added == 0 ? '整季分流已在下載列表中' : '整季已加入 $added 條分流（上限 500），已有工作會自動略過')\n                : (added == 0 ? '整季集數已在下載列表中' : '整季已加入 $added 集（上限 500），已有工作會自動略過'),")
rep('lib/detail_screen.dart',
    "        episodeStreamTotalLabel(drama.category, drama.episodes),",
    "        episodeStreamTotalLabel(drama.category, drama.episodes, movie: isMovieDrama(drama)),")
rep('lib/detail_screen.dart',
    "                                  category: drama.category,\n                                  currentNumber: watched?.episode,",
    "                                  category: drama.category,\n                                  movie: isMovieDrama(drama),\n                                  currentNumber: watched?.episode,")
rep('lib/detail_screen.dart',
    "                                category: drama.category,\n                                key: ValueKey('episode-${episode.number}'),",
    "                                category: drama.category,\n                                movie: isMovieDrama(drama),\n                                key: ValueKey('episode-${episode.number}'),")

# download_picker.dart
rep('lib/download_picker.dart',
    "import 'episode_browser.dart';",
    "import 'episode_browser.dart';\nimport 'movie_stream.dart';")
rep('lib/download_picker.dart',
    "        const SnackBar(content: Text('已選取前 500 集；可清空後依分組選擇其他集數，或從探索頁使用整劇批次下載')),",
    "        SnackBar(\n          content: Text(\n            isMovieDrama(widget.detail.drama)\n                ? '已選取前 500 條分流；可清空後依分組選擇其他分流，或從探索頁使用整劇批次下載'\n                : '已選取前 500 集；可清空後依分組選擇其他集數，或從探索頁使用整劇批次下載',\n          ),\n        ),")
rep('lib/download_picker.dart',
    "      ).showSnackBar(const SnackBar(content: Text('一次最多加入 500 集，請分批下載')));",
    "      ).showSnackBar(SnackBar(content: Text(isMovieDrama(widget.detail.drama) ? '一次最多加入 500 條分流，請分批下載' : '一次最多加入 500 集，請分批下載')));")
rep('lib/download_picker.dart',
    "        title: const Text('下載選集'),",
    "        title: Text(isMovieDrama(widget.detail.drama) ? '下載分流' : '下載選集'),")
rep('lib/download_picker.dart',
    "                      '已選 VIP 集可能只能下載試看內容。',",
    "                      isMovieDrama(widget.detail.drama)\n                          ? '已選 VIP 分流可能只能下載試看內容。'\n                          : '已選 VIP 集可能只能下載試看內容。',")
rep('lib/download_picker.dart',
    "                    category: widget.detail.drama.category,\n                    selectedNumbers: {",
    "                    category: widget.detail.drama.category,\n                    movie: isMovieDrama(widget.detail.drama),\n                    selectedNumbers: {")
rep('lib/download_picker.dart',
    "                    label: Text('加入下載 · ${_selected.length} 集'),",
    "                    label: Text('加入下載 · ${_selected.length} ${isMovieDrama(widget.detail.drama) ? '條分流' : '集'}'),")

# drama_actions.dart
rep('lib/drama_actions.dart',
    "import 'models.dart';",
    "import 'models.dart';\nimport 'movie_stream.dart';")
rep('lib/drama_actions.dart',
    "      ('download', '下載選集', Icons.download_outlined),",
    "      ('download', isMovieDrama(drama) ? '下載分流' : '下載選集', Icons.download_outlined),")

# player_controls.dart
rep('lib/player_controls.dart',
    "    this.category = '',\n  });",
    "    this.category = '',\n    this.movie = false,\n  });")
rep('lib/player_controls.dart',
    "  final String category;\n",
    "  final String category;\n  final bool movie;\n")
rep('lib/player_controls.dart',
    "                                        widget.category,\n                                        previous: true,\n                                      ),",
    "                                        widget.category,\n                                        previous: true,\n                                        movie: widget.movie,\n                                      ),")
rep('lib/player_controls.dart',
    "                                        widget.category,\n                                        previous: false,\n                                      ),",
    "                                        widget.category,\n                                        previous: false,\n                                        movie: widget.movie,\n                                      ),")
rep('lib/player_controls.dart',
    "                                                  label: const Text('選集'),",
    "                                                  label: Text(widget.movie ? '分流' : '選集'),")
print('phase1 done')
