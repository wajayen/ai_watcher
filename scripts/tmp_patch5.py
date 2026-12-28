# -*- coding: utf-8 -*-
import io
p = 'lib/player_screen.dart'
t = io.open(p, encoding='utf-8').read()
def rep(old, new, count=1):
    global t
    n = t.count(old)
    assert n == count, (old[:70], n, count)
    t = t.replace(old, new)
    print('OK', old[:50], count)
M = 'movie: isMovieDrama(widget.detail.drama),'
rep('episodeStreamBoundaryLabel(\n            widget.detail.drama.category,\n            first: true,',
    'episodeStreamBoundaryLabel(\n            widget.detail.drama.category,\n            ' + M + '\n            first: true,')
rep('episodeStreamBoundaryLabel(\n            widget.detail.drama.category,\n            first: false,',
    'episodeStreamBoundaryLabel(\n            widget.detail.drama.category,\n            ' + M + '\n            first: false,')
rep('episodeStreamLabel(\n          widget.detail.drama.category,\n          widget.detail.episodes[next].number,',
    'episodeStreamLabel(\n          widget.detail.drama.category,\n          ' + M + '\n          widget.detail.episodes[next].number,')
rep('PlayerMenu(\n              section: section,\n              category: widget.detail.drama.category,',
    'PlayerMenu(\n              section: section,\n              category: widget.detail.drama.category,\n              ' + M)
rep('TelevisionEpisodeDialog(\n          episodes: widget.detail.episodes,\n          category: widget.detail.drama.category,',
    'TelevisionEpisodeDialog(\n          episodes: widget.detail.episodes,\n          category: widget.detail.drama.category,\n          ' + M)
rep('TelevisionControls(\n            player: _player,\n            category: widget.detail.drama.category,',
    'TelevisionControls(\n            player: _player,\n            category: widget.detail.drama.category,\n            ' + M)
rep('PlayerEpisodeGrid(\n      episodes: widget.detail.episodes,\n      category: widget.detail.drama.category,',
    'PlayerEpisodeGrid(\n      episodes: widget.detail.episodes,\n      category: widget.detail.drama.category,\n      ' + M)
rep('episodeStreamStepLabel(\n              widget.detail.drama.category,\n              previous: true,',
    'episodeStreamStepLabel(\n              widget.detail.drama.category,\n              ' + M + '\n              previous: true,')
rep('episodeStreamStepLabel(\n              widget.detail.drama.category,\n              previous: false,',
    'episodeStreamStepLabel(\n              widget.detail.drama.category,\n              ' + M + '\n              previous: false,')
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('done')
