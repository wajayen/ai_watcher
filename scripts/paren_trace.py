# -*- coding: utf-8 -*-
import io
lines = io.open('scripts/patch_dl.py', 'r', encoding='utf-8', newline='').read().split('\n')
depth = 0
for i, l in enumerate(lines[:80], start=1):
    b = l.count('(') - l.count(')')
    depth += b
    print(i, b, depth, l[:60])
