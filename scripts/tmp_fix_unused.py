# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_local_discovery.go'
t = io.open(p, encoding='utf-8').read()
for sep in ('\r\n', '\n'):
    old = '	added := 0' + sep + '	var walkErr error' + sep
    if old in t:
        t = t.replace(old, '	added := 0' + sep, 1)
        break
else:
    raise SystemExit('not found')
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
