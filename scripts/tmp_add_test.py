# -*- coding: utf-8 -*-
import sys, io
sys.stdout.reconfigure(encoding='utf-8')
p = r'C:\ai\code\ai_watcher\native\core\app_storage_test.go'
t = io.open(p, encoding='utf-8').read()
sep = '\r\n' if '\r\n' in t else '\n'
test = sep.join([
'',
'func TestMigrationRegistersExistingVideos(t *testing.T) {',
'	engine, id := storageFixture(t)',
'	target := t.TempDir()',
'	if err := engine.moveDownloads(context.Background(), target); err != nil {',
'		t.Fatal(err)',
'	}',
'	extra := filepath.Join(engine.downloads.root, "舊劇庫", "02.mp4")',
'	if err := os.MkdirAll(filepath.Dir(extra), 0700); err != nil {',
'		t.Fatal(err)',
'	}',
'	if err := os.WriteFile(extra, []byte("legacy-video"), 0600); err != nil {',
'		t.Fatal(err)',
'	}',
'	manager := engine.downloads',
'	manager.mu.Lock()',
'	err := manager.registerLocalVideosLocked()',
'	manager.mu.Unlock()',
'	if err != nil {',
'		t.Fatal(err)',
'	}',
'	jobs, err := manager.snapshot()',
'	if err != nil || len(jobs) != 2 {',
'		t.Fatalf("snapshot jobs: %+v %v", jobs, err)',
'	}',
'	var found bool',
'	for _, job := range jobs {',
'		if job.ID == id || job.State != "completed" {',
'			continue',
'		}',
'		found = true',
'		if job.Folder != "舊劇庫" || job.File != "02.mp4" || job.Bytes != 12 || job.Index != 2 {',
'			t.Fatalf("discovered job: %+v", job)',
'		}',
'		plan, ok, err := manager.localPlan(job.Drama.ID, job.Index, "")',
'		if err != nil || !ok || plan.File == "" {',
'			t.Fatalf("local playback plan: %+v %v %v", plan, ok, err)',
'		}',
'	}',
'	if !found {',
'		t.Fatal("existing video was not registered")',
'	}',
'}',
])
t = t.rstrip() + sep + test
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('ok')
