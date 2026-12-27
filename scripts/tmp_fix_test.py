# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_storage_test.go'
t = io.open(p, encoding='utf-8').read()
old = '		plan, ok, err := manager.localPlan(job.Drama.ID, job.Index, "")'
new = '		plan, ok, err := manager.localPlan(job.Drama.ID, job.Index)'
assert old in t
t = t.replace(old, new, 1)
old2 = '		if err != nil || !ok || plan.File == "" {'
new2 = '		if err != nil || !ok || !plan.Local || plan.URL == "" {'
assert old2 in t
t = t.replace(old2, new2, 1)
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
