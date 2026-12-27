# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_local_discovery.go'
t = io.open(p, encoding='utf-8').read()
old = '			dramaID := nativeDownloadID(title+"\\x00"+folder, index)'
new = '			dramaID := sourceHongguo + ":" + nativeDownloadID(title+"\\x00"+folder, index)'
assert old in t, repr(old)
t = t.replace(old, new, 1)
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
