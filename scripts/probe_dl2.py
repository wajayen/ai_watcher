# -*- coding: utf-8 -*-
import io
raw = io.open('lib/downloads_screen.dart', 'rb').read()
i = raw.find(b"PopupMenuItem(value: 'merge'")
seg = raw[i:i+120]
print(repr(seg))
for enc in ('utf-8', 'cp950', 'gbk'):
    try:
        print(enc, '->', seg.decode(enc, errors='replace'))
    except Exception as e:
        print(enc, 'fail', e)
