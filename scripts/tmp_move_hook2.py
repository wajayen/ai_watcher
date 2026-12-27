# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_storage.go'
t = io.open(p, encoding='utf-8').read()
sep = '\r\n' if '\r\n' in t else '\n'
old = sep.join([
'	if err == nil {',
'		manager.root = target',
'		if regErr := manager.registerLocalVideosLocked(); regErr != nil {',
'			engine.downloader.recordDiagnostic(diagnosticEvent{Level: "warning", Event: "local_discovery", Message: fmt.Sprintf("收錄本機影片失敗：%v", regErr)})',
'		}',
'	}',
])
new = '	if err == nil {\n\t\tmanager.root = target\n\t}'
assert old in t
t = t.replace(old, new, 1)
old2 = sep.join([
'	defer func() {',
'		engine.mu.Lock()',
'		manager.mu.Lock()',
'		manager.moving = false',
'		manager.requestPolicyRefresh()',
'		delete(engine.work, "storage")',
])
assert old2 in t, 'defer block not found'
new2 = sep.join([
'	defer func() {',
'		engine.mu.Lock()',
'		manager.mu.Lock()',
'		manager.moving = false',
'		if manager.root != "" {',
'			if regErr := manager.registerLocalVideosLocked(); regErr != nil {',
'				engine.downloader.recordDiagnostic(diagnosticEvent{Level: "warning", Event: "local_discovery", Message: fmt.Sprintf("收錄本機影片失敗：%v", regErr)})',
'			}',
'		}',
'		manager.requestPolicyRefresh()',
'		delete(engine.work, "storage")',
])
t = t.replace(old2, new2, 1)
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
