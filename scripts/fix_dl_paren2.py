# -*- coding: utf-8 -*-
import io
t = io.open('scripts/patch_dl.py', 'r', encoding='utf-8', newline='').read()
# 移除第 36 行多餘的開括號
t = t.replace("     ('''          PopupMenuItem(value: 'merge', child: Text('TONGJU')),",
              "     '''          PopupMenuItem(value: 'merge', child: Text('TONGJU')),")
# 收尾補回 patch( 的閉括號
t = t.replace("async {'''),\n)]", "async {'''),\n)])")
io.open('scripts/patch_dl.py', 'w', encoding='utf-8', newline='').write(t)
print('fixed2')
