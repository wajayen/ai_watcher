# -*- coding: utf-8 -*-
import io
p = 'lib/episode_browser.dart'
t = io.open(p, encoding='utf-8').read()
def rep(old, new, count=1):
    global t
    n = t.count(old)
    assert n == count, (old[:70], n, count)
    t = t.replace(old, new)
    print('OK', old[:50], count)
rep("'$title · ${episodeStreamCountLabel(category, episodes.length)}',",
    "'$heading · ${episodeStreamCountLabel(category, episodes.length, movie: isMovie)}',")
rep("tooltip: '上一組選集',", "tooltip: isMovie ? '上一組分流' : '上一組選集',")
rep("tooltip: '下一組選集',", "tooltip: isMovie ? '下一組分流' : '下一組選集',")
rep("episodeStreamRange(\n                                category,\n                                episodes[i * episodePageSize].number,",
    "episodeStreamRange(\n                                category,\n                                movie: isMovie,\n                                episodes[i * episodePageSize].number,")
rep("          page: _page,\n          title: widget.title,\n          currentNumber: widget.currentNumber,",
    "          page: _page,\n          title: widget.title,\n          category: widget.category,\n          movie: widget.movie,\n          currentNumber: widget.currentNumber,")
rep("                    category: widget.category,\n                    current:",
    "                    category: widget.category,\n                    movie: widget.movie,\n                    current:")
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('done')
