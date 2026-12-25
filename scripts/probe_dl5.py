# -*- coding: utf-8 -*-
import io
raw = io.open('lib/downloads_screen.dart', 'rb').read()
t = raw.decode('utf-8')
i = raw.find(b"PopupMenuItem(value: 'merge'")
seg = raw[i:i+70].decode('utf-8')
print(repr(seg))
print('count seg', t.count(seg))
j = raw.find(b'\xe5\x90\x8c\xe5\x8a\x87')
print('utf8 tongju bytes pos', j)
print(repr(raw[j-40:j+40].decode('utf-8', errors='replace')))
print('count TONGJU literal', t.count('\u540c\u5287\u96c6\u5408\u4e26'))
