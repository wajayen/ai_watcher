package core

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestDownloadIndexRescuePreservesOriginalAndRejectsWrites(t *testing.T) {
	for _, mode := range []string{"invalid-row", "backup", "changed", "duplicate"} {
		t.Run(mode, func(t *testing.T) {
			root := t.TempDir()
			primary := filepath.Join(root, "index.json")
			record := nativeDownloadRecord{nativeDownloadJob: nativeDownloadJob{
				ID: nativeDownloadID("hongguo:100", 1), Drama: nativeDrama{ID: "hongguo:100", Source: "hongguo", Title: "synthetic"},
				Index: 1, State: "paused",
			}}
			valid, err := json.Marshal([]nativeDownloadRecord{record})
			if err != nil {
				t.Fatal(err)
			}
			raw := append(append([]byte{}, valid[:len(valid)-1]...), []byte(",{\"index\":\"damaged\"}]")...)
			if mode == "backup" {
				raw = []byte("{bad")
			}
			if mode == "duplicate" {
				raw, err = json.Marshal([]nativeDownloadRecord{record, record})
				if err != nil {
					t.Fatal(err)
				}
			}
			if err := os.WriteFile(primary, raw, 0600); err != nil {
				t.Fatal(err)
			}
			if mode == "backup" || mode == "duplicate" {
				if err := os.WriteFile(filepath.Join(root, "index.last-good.json"), valid, 0600); err != nil {
					t.Fatal(err)
				}
			}
			manager := &nativeDownloads{root: root, jobs: map[string]*nativeDownloadRecord{}}
			manager.loadErr = manager.load()
			jobs, err := manager.snapshot()
			if err != nil || len(jobs) != 1 || jobs[0].ID != record.ID {
				t.Fatalf("readonly jobs %v, error %v", jobs, err)
			}
			if manager.controlContext(context.Background(), record.ID, "remove", "") == nil {
				t.Fatal("removal allowed during rescue")
			}
			if mode == "changed" {
				if err := os.WriteFile(primary, valid, 0600); err != nil {
					t.Fatal(err)
				}
				if manager.repairDownloadIndex() == nil {
					t.Fatal("replaced modified index")
				}
				return
			}
			if err := manager.repairDownloadIndex(); err != nil {
				t.Fatal(err)
			}
			archives, err := filepath.Glob(filepath.Join(root, "index.damaged-*.json"))
			if err != nil || len(archives) != 1 {
				t.Fatalf("missing original index: %v %v", archives, err)
			}
			original, err := os.ReadFile(archives[0])
			if err != nil || string(original) != string(raw) {
				t.Fatalf("damaged index was not preserved: %v", err)
			}
			persisted, err := os.ReadFile(primary)
			if err != nil {
				t.Fatal(err)
			}
			records, rejected, err := decodeDownloadIndex(persisted)
			if err != nil || rejected != 0 || len(records) != 1 || records[0].ID != record.ID {
				t.Fatalf("invalid repaired index: %v %d %v", records, rejected, err)
			}
		})
	}
}

func TestDownloadIndexRescanRecoversOrphanedDirectories(t *testing.T) {
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "index.json"), []byte("{bad"), 0600); err != nil {
		t.Fatal(err)
	}
	directory := filepath.Join(root, "0123456789abcdef0123456789abcdef")
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(directory, "media.mp4"), []byte("payload"), 0600); err != nil {
		t.Fatal(err)
	}
	manager := &nativeDownloads{root: root, jobs: map[string]*nativeDownloadRecord{}}
	manager.loadErr = manager.load()
	jobs, err := manager.snapshot()
	if err != nil || len(jobs) != 1 || jobs[0].ID != filepath.Base(directory) {
		t.Fatalf("rescanned jobs %v, error %v", jobs, err)
	}
	if jobs[0].State != "completed" || jobs[0].File != "media.mp4" {
		t.Fatalf("unexpected rescued job %+v", jobs[0])
	}
}

func TestDownloadIndexMarksMissingDownloadFiles(t *testing.T) {
	root := t.TempDir()
	id := "0123456789abcdef0123456789abcdef"
	previous := nativeSourceRegistryStatus[sourceHongguo]
	nativeSourceRegistryStatus[sourceHongguo] = "active"
	t.Cleanup(func() { nativeSourceRegistryStatus[sourceHongguo] = previous })
	directory := filepath.Join(root, id)
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".download-naming.json"), []byte("[]"), 0600); err != nil {
		t.Fatal(err)
	}
	manager := &nativeDownloads{root: root, jobs: map[string]*nativeDownloadRecord{
		id: {
			nativeDownloadJob: nativeDownloadJob{
				ID:      id,
				Drama:   nativeDrama{ID: "hongguo:" + id, Source: "hongguo", Title: "遺失檔案測試"},
				Index:   1,
				State:   "paused",
				Created: time.Now().Unix(),
			},
			File: "media.mp4",
		},
	}}
	manager.loadErr = manager.load()
	jobs, err := manager.snapshot()
	if err != nil || len(jobs) != 1 {
		t.Fatalf("jobs %v, error %v", jobs, err)
	}
	if jobs[0].State != "failed" || jobs[0].StopReason != "missing_file" || jobs[0].Error != "文件已遺失，請重新下載" {
		t.Fatalf("unexpected job %+v", jobs[0])
	}
}
