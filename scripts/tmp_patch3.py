# -*- coding: utf-8 -*-
import io
p = 'lib/episode_browser.dart'
t = io.open(p, encoding='utf-8').read()
def rep(old, new, count=1):
    global t
    n = t.count(old)
    assert n == count, (old[:60], n, count)
    t = t.replace(old, new)
    print('OK', old[:50], count)
def repAll(old, new):
    global t
    t = t.replace(old, new)
    print('OK all', old[:40])
rep("final isMovie = movie || isMovieCategory(category);", "@@DEF@@", 2)
repAll("isMovieCategory(category)", "isMovie")
repAll("@@DEF@@", "final isMovie = movie || isMovieCategory(category);")
io.open(p, 'w', encoding='utf-8', newline='').write(t)
