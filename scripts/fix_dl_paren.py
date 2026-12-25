# -*- coding: utf-8 -*-
import io
t = io.open('scripts/patch_dl.py', 'r', encoding='utf-8', newline='').read()
old = "async {'''),\n])"
assert t.count(old) == 1, t.count(old)
t = t.replace(old, "async {'''),\n)]")
io.open('scripts/patch_dl.py', 'w', encoding='utf-8', newline='').write(t)
print('fixed')
