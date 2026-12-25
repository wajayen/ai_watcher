# -*- coding: utf-8 -*-
import io, re
t = io.open('lib/media_exports.dart', 'r', encoding='utf-8', newline='').read()
for m in re.finditer(r'_task', t):
    print(repr(t[m.start()-60:m.start()+160]))
print('---imports---')
print('\n'.join(l for l in t.split('\r\n')[:40]))
