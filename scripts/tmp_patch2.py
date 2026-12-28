# -*- coding: utf-8 -*-
import io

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

# television_controls.dart
rep('lib/television_controls.dart',
    "    this.category = '',\n  });",
    "    this.category = '',\n    this.movie = false,\n  });", 2)
rep('lib/television_controls.dart',
    "  final String category;\n",
    "  final String category;\n  final bool movie;\n", 2)
rep('lib/television_controls.dart',
    "                                widget.category,\n                                previous: true,\n                              ),",
    "                                widget.category,\n                                previous: true,\n                                movie: widget.movie,\n                              ),")
rep('lib/television_controls.dart',
    "                                widget.category,\n                                previous: false,\n                              ),",
    "                                widget.category,\n                                previous: false,\n                                movie: widget.movie,\n                              ),")
rep('lib/television_controls.dart',
    "                              label: '選集',",
    "                              label: widget.movie ? '分流' : '選集',")
rep('lib/television_controls.dart',
    "      title: Text('選集 · ${episodeStreamTotalLabel(category, episodes.length)}'),",
    "      title: Text('${movie ? '分流' : '選集'} · ${episodeStreamTotalLabel(category, episodes.length, movie: movie)}'),")
rep('lib/television_controls.dart',
    "              category: category,\n              current: index == currentIndex,",
    "              category: category,\n              movie: movie,\n              current: index == currentIndex,")

# player_menu.dart
rep('lib/player_menu.dart',
    "    this.category = '',\n    this.onTracks,\n  });",
    "    this.category = '',\n    this.movie = false,\n    this.onTracks,\n  });")
rep('lib/player_menu.dart',
    "  final String category;\n",
    "  final String category;\n  final bool movie;\n", 2)
rep('lib/player_menu.dart',
    "      PlayerMenuSection.episodes =>\n        '選集 · ${episodeStreamTotalLabel(widget.category, widget.episodes.length)}',",
    "      PlayerMenuSection.episodes =>\n        '${widget.movie ? '分流' : '選集'} · ${episodeStreamTotalLabel(widget.category, widget.episodes.length, movie: widget.movie)}',")
rep('lib/player_menu.dart',
    "                      category: widget.category,\n                      currentIndex: widget.currentIndex,",
    "                      category: widget.category,\n                      movie: widget.movie,\n                      currentIndex: widget.currentIndex,")
rep('lib/player_menu.dart',
    "    this.keyPrefix = 'play-episode',\n    this.category = '',\n  });",
    "    this.keyPrefix = 'play-episode',\n    this.category = '',\n    this.movie = false,\n  });")
rep('lib/player_menu.dart',
    "  Widget build(BuildContext context) => EpisodeBrowser(\n    episodes: episodes,\n    category: category,",
    "  Widget build(BuildContext context) => EpisodeBrowser(\n    episodes: episodes,\n    category: category,\n    movie: movie,")

# remote_widgets.dart
rep('lib/remote_widgets.dart',
    "    this.category = '',\n    this.current = false,",
    "    this.category = '',\n    this.movie = false,\n    this.current = false,")
rep('lib/remote_widgets.dart',
    "  final String category;\n  final bool current;",
    "  final String category;\n  final bool movie;\n  final bool current;")
rep('lib/remote_widgets.dart',
    "    label: '${episodeStreamLabel(category, number)}${vip ? '，VIP 試看' : ''}',",
    "    label: '${episodeStreamLabel(category, number, movie: movie)}${vip ? '，VIP 試看' : ''}',")

# episode_browser.dart
rep('lib/episode_browser.dart',
    "    this.category = '',\n    this.title = '選集',\n  });",
    "    this.category = '',\n    this.movie = false,\n    this.title = '選集',\n  });", 2)
rep('lib/episode_browser.dart',
    "  final String category;\n",
    "  final String category;\n  final bool movie;\n", 2)
rep('lib/episode_browser.dart',
    "  Future<void> _jump(BuildContext context) async {\n    final controller = TextEditingController();",
    "  Future<void> _jump(BuildContext context) async {\n    final isMovie = movie || isMovieCategory(category);\n    final controller = TextEditingController();")
rep('lib/episode_browser.dart',
    "    final count = (episodes.length / episodePageSize).ceil();",
    "    final isMovie = movie || isMovieCategory(category);\n    final heading = isMovie && title == '選集' ? '分流' : title;\n    final count = (episodes.length / episodePageSize).ceil();")
rep('lib/episode_browser.dart', "isMovieCategory(category)", "isMovie", 5)
rep('lib/episode_browser.dart',
    "                  '$title · ${episodeStreamCountLabel(category, episodes.length)}',",
    "                  '$heading · ${episodeStreamCountLabel(category, episodes.length, movie: isMovie)}',")
rep('lib/episode_browser.dart',
    "                  tooltip: '上一組選集',",
    "                  tooltip: isMovie ? '上一組分流' : '上一組選集',")
rep('lib/episode_browser.dart',
    "                  tooltip: '下一組選集',",
    "                  tooltip: isMovie ? '下一組分流' : '下一組選集',")
rep('lib/episode_browser.dart',
    "                              episodeStreamRange(\n                                category,\n                                episodes[i * episodePageSize].number,",
    "                              episodeStreamRange(\n                                category,\n                                movie: isMovie,\n                                episodes[i * episodePageSize].number,")
rep('lib/episode_browser.dart',
    "          episodes: widget.episodes,\n          page: _page,\n          title: widget.title,",
    "          episodes: widget.episodes,\n          page: _page,\n          title: widget.title,\n          category: widget.category,\n          movie: widget.movie,")
rep('lib/episode_browser.dart',
    "                    category: widget.category,\n                    current:",
    "                    category: widget.category,\n                    movie: widget.movie,\n                    current:")
print('phase2 done')
