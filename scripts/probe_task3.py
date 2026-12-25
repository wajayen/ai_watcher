# -*- coding: utf-8 -*-
import io, re, glob
for f in glob.glob('lib/*.dart'):
    t = io.open(f, 'r', encoding='utf-8', newline='').read()
    for pat in ('Future<T> _task', 'class AppFailure', 'Future<String> _task', 'void _check', 'double progress'):
        if pat in t:
            print(f, pat, t.count(pat))
t = io.open('lib/media_library.dart', 'r', encoding='utf-8', newline='').read()
i = t.find('_task(')
while i >= 0:
    seg = t[i:i+300]
    if 'Future' in t[max(0,i-200):i]:
        print('DEF?', repr(t[max(0,i-250):i+350]))
        break
    i = t.find('_task(', i+1)
