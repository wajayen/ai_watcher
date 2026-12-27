# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_storage.go'
t = io.open(p, encoding='utf-8').read()
old = '\tif err == nil {\n\t\tmanager.root = target\n\t}'
new = ('\tif err == nil {\n'
       '\t\tmanager.root = target\n'
       '\t\tif regErr := manager.registerLocalVideosLocked(); regErr != nil {\n'
       '\t\t\tengine.downloader.recordDiagnostic(diagnosticEvent{Level: "warning", Event: "local_discovery", Message: fmt.Sprintf("收錄本機影片失敗：%v", regErr)})\n'
       '\t\t}\n'
       '\t}')
assert old in t, 'old block not found'
t = t.replace(old, new, 1)
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
