# -*- coding: utf-8 -*-
import io
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
TONG_JU = '\u540c\u5287\u96c6\u5408\u4e26'
old = '''          PopupMenuItem(value: 'merge', child: Text('TONGJU')),
'''.replace('TONGJU', TONG_JU)
old_c = old.replace('\n', '\r\n')
print('lf count', t.count(old))
print('crlf count', t.count(old_c))
print('repr old_c tail', repr(old_c[-30:]))
print('repr file seg', repr(t[t.find("PopupMenuItem(value: 'merge'"):t.find("PopupMenuItem(value: 'merge'")+90]))
