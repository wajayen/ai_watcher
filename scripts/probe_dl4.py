# -*- coding: utf-8 -*-
import io
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
i = t.find("PopupMenuItem(value: 'merge'")
print(repr(t[i-30:i+80]))
print('count core', t.count("PopupMenuItem(value: 'merge', child: Text('\u540c\u5287\u96c6\u5408\u4e26')),"))
