package core

import (
	"context"
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

func storageFixture(t *testing.T) (*nativeEngine, string) {
	t.Helper()
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(engine.downloads.close)
	id := nativeDownloadID("hongguo:70001", 1)
	manager := engine.downloads
	if err := os.MkdirAll(filepath.Join(manager.root, id), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(manager.root, id, "media.mp4"), []byte("synthetic-video"), 0600); err != nil {
		t.Fatal(err)
	}
	manager.mu.Lock()
	manager.jobs[id] = &nativeDownloadRecord{nativeDownloadJob: nativeDownloadJob{
		ID: id, Index: 1, Drama: nativeDrama{ID: "hongguo:70001", Source: "hongguo"},
		State: "completed", Bytes: 15}, File: "media.mp4", MP4Ready: true}
	saveErr := manager.saveLocked()
	manager.mu.Unlock()
	if saveErr != nil {
		t.Fatal(saveErr)
	}
	if err := manager.flushDownloads(context.Background()); err != nil {
		t.Fatal(err)
	}
	return engine, id
}

func TestDownloadRemovalRetainsFileUntilIntentIsSaved(t *testing.T) {
	engine, id := storageFixture(t)
	manager := engine.downloads
	index := filepath.Join(manager.root, "index.json")
	if err := os.Remove(index); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(index, 0700); err != nil {
		t.Fatal(err)
	}
	if err := manager.removeDownload(context.Background(), id, ""); err == nil {
		t.Fatal("expected intent persistence failure")
	}
	media := filepath.Join(manager.root, id, "media.mp4")
	if _, err := os.Stat(media); err != nil {
		t.Fatal("media deleted before intent was saved", err)
	}
	if err := os.Remove(index); err != nil {
		t.Fatal(err)
	}
	if err := manager.removeDownload(context.Background(), id, ""); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(media); !os.IsNotExist(err) {
		t.Fatal("saved removal intent did not remove media", err)
	}
}

func TestDownloadMigrationPreservesMediaAndRestartLocation(t *testing.T) {
	engine, id := storageFixture(t)
	old := engine.downloads.root
	target := t.TempDir()
	if err := engine.moveDownloads(context.Background(), target); err != nil {
		t.Fatal(err)
	}
	location := nativeDownloadLocation(engine.directory)
	if location != engine.downloads.root || location == old {
		t.Fatal("new location was not persisted")
	}
	if _, err := os.Stat(old); !os.IsNotExist(err) {
		t.Fatal("old media not cleaned after successful migration")
	}
	if body, err := os.ReadFile(filepath.Join(location, id, "media.mp4")); err != nil || string(body) != "synthetic-video" {
		t.Fatalf("media not copied: %v", err)
	}
	info, err := engine.storage()
	if err != nil || info.Files < 2 || info.Bytes < 15 || info.Free < 1 {
		t.Fatalf("storage stats: %+v %v", info, err)
	}
	restarted := newNativeDownloads(engine)
	defer restarted.close()
	if len(restarted.jobs) != 1 || restarted.jobs[id].State != "completed" {
		t.Fatal("restart lost jobs")
	}
}

func TestMigrationFailureLeavesSourceAndExistingTargetIntact(t *testing.T) {
	engine, _ := storageFixture(t)
	old := engine.downloads.root
	parent := t.TempDir()
	existing := filepath.Join(parent, "zhenguojian-downloads")
	os.Mkdir(existing, 0700)
	os.WriteFile(filepath.Join(existing, "user-file"), []byte("keep"), 0600)
	if err := engine.moveDownloads(context.Background(), parent); err == nil {
		t.Fatal("existing directory overwritten")
	}
	if _, err := os.Stat(filepath.Join(existing, "user-file")); err != nil {
		t.Fatal("existing content removed")
	}
	if engine.downloads.root != old {
		t.Fatal("failed migration changed root")
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	empty := t.TempDir()
	if err := engine.moveDownloads(ctx, empty); err == nil {
		t.Fatal("cancelled migration succeeded")
	}
	if _, err := os.Stat(old); err != nil {
		t.Fatal("source removed after cancellation")
	}
	if _, err := os.Stat(filepath.Join(empty, "zhenguojian-downloads")); !os.IsNotExist(err) {
		t.Fatal("partial target not cleaned")
	}
}

func TestMediaLeasePreventsMigrationAndDeletingSourceFiles(t *testing.T) {
	engine, id := storageFixture(t)
	if _, err := engine.workLease("media", "start"); err != nil {
		t.Fatal(err)
	}
	if _, err := engine.workLease("media", "start"); err == nil {
		t.Fatal("parallel media operations accepted")
	}
	if err := engine.moveDownloads(context.Background(), t.TempDir()); err == nil {
		t.Fatal("moving busy media")
	}
	if err := engine.downloads.control(id, "remove"); err == nil {
		t.Fatal("deleting active input")
	}
	if _, err := engine.workLease("media", "end"); err != nil {
		t.Fatal(err)
	}
	if err := engine.downloads.control(id, "remove"); err != nil {
		t.Fatal(err)
	}
}

func TestMigrationRejectsContainmentAndSymbolicLinks(t *testing.T) {
	engine, _ := storageFixture(t)
	if err := engine.moveDownloads(context.Background(), engine.downloads.root); err == nil {
		t.Fatal("nested destination accepted")
	}
	outside := t.TempDir()
	if err := os.Symlink(outside, filepath.Join(engine.downloads.root, "link")); err != nil {
		t.Skip(err)
	}
	if err := engine.moveDownloads(context.Background(), t.TempDir()); err == nil {
		t.Fatal("followed symlink")
	}
	if _, err := os.Stat(outside); err != nil {
		t.Fatal("removed linked directory")
	}
}

func TestCustomDownloadDirectoryUsesExactPathAndSurvivesRestart(t *testing.T) {
	for _, existing := range []bool{false, true} {
		engine, id := storageFixture(t)
		target := filepath.Join(t.TempDir(), "My Videos", "Download Here")
		if existing {
			if err := os.MkdirAll(target, 0700); err != nil {
				t.Fatal(err)
			}
		}
		if err := engine.moveDownloads(context.Background(), target, true); err != nil {
			t.Fatal(err)
		}
		canonical, err := filepath.EvalSymlinks(target)
		if err != nil {
			t.Fatal(err)
		}
		if engine.downloads.root != canonical || nativeDownloadLocation(engine.directory) != canonical {
			t.Fatalf("custom path was changed: actual=%q canonical=%q selected=%q", engine.downloads.root, canonical, target)
		}
		if _, err := os.Stat(filepath.Join(target, "zhenguojian-downloads")); !os.IsNotExist(err) {
			t.Fatal("fixed child folder was added")
		}
		reopened := newNativeDownloads(engine)
		if reopened.loadErr != nil || reopened.jobs[id] == nil {
			t.Fatal("custom location did not survive restart", reopened.loadErr)
		}
		reopened.close()
	}
}
func TestCustomDownloadDirectoryPreservesNonemptyAndCurrentTargets(t *testing.T) {
	engine, _ := storageFixture(t)
	target := t.TempDir()
	keep := filepath.Join(target, "keep.txt")
	if err := os.WriteFile(keep, []byte("preserved"), 0600); err != nil {
		t.Fatal(err)
	}
	original := engine.downloads.root
	if err := engine.moveDownloads(context.Background(), target, true); err == nil {
		t.Fatal("nonempty custom directory overwritten")
	}
	if data, err := os.ReadFile(keep); err != nil || string(data) != "preserved" {
		t.Fatal("user file lost", err)
	}
	if engine.downloads.root != original {
		t.Fatal("failed move changed location")
	}
	if err := engine.moveDownloads(context.Background(), original, true); err != nil {
		t.Fatal("current location should be idempotent", err)
	}
}
func TestStorageAccessRetryRecoversAfterUnavailableDirectory(t *testing.T) {
	directory := t.TempDir()
	external := filepath.Join(t.TempDir(), "external")
	if err := os.WriteFile(external, []byte("unavailable"), 0600); err != nil {
		t.Fatal(err)
	}
	pointer := []byte(`{"directory":` + strconv.Quote(external) + `}`)
	if err := os.WriteFile(filepath.Join(directory, "download-location.json"), pointer, 0600); err != nil {
		t.Fatal(err)
	}
	engine, err := newNativeEngine(directory)
	if err != nil {
		t.Fatal(err)
	}
	defer engine.downloads.close()
	if engine.downloads.loadErr == nil {
		t.Fatal("unavailable directory accepted")
	}
	if err := os.Remove(external); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(external, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(external, "index.json"), []byte("not-json"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := engine.downloads.retryStorageAccess(); err == nil {
		t.Fatal("corrupt index accepted after permission retry")
	}
	if body, err := os.ReadFile(filepath.Join(external, "index.json")); err != nil || string(body) != "not-json" {
		t.Fatal("corrupt original changed", err)
	}
	if err := os.WriteFile(filepath.Join(external, "index.json"), []byte("[]"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := engine.downloads.retryStorageAccess(); err != nil {
		t.Fatal(err)
	}
	if _, err := engine.downloads.snapshot(); err != nil {
		t.Fatal("downloads remained unavailable", err)
	}
	if err := engine.downloads.retryStorageAccess(); err != nil {
		t.Fatal("repeat retry failed", err)
	}
}

func TestMigrationRegistersExistingVideos(t *testing.T) {
	engine, id := storageFixture(t)
	target := t.TempDir()
	if err := engine.moveDownloads(context.Background(), target); err != nil {
		t.Fatal(err)
	}
	extra := filepath.Join(engine.downloads.root, "舊劇庫", "02.mp4")
	if err := os.MkdirAll(filepath.Dir(extra), 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(extra, []byte("legacy-video"), 0600); err != nil {
		t.Fatal(err)
	}
	manager := engine.downloads
	manager.mu.Lock()
	err := manager.registerLocalVideosLocked()
	manager.mu.Unlock()
	if err != nil {
		t.Fatal(err)
	}
	jobs, err := manager.snapshot()
	if err != nil || len(jobs) != 2 {
		t.Fatalf("snapshot jobs: %+v %v", jobs, err)
	}
	var found bool
	for _, job := range jobs {
		if job.ID == id || job.State != "completed" {
			continue
		}
		found = true
		if job.Folder != "舊劇庫" || job.File != "02.mp4" || job.Bytes != 12 || job.Index != 2 {
			t.Fatalf("discovered job: %+v", job)
		}
		plan, ok, err := manager.localPlan(job.Drama.ID, job.Index)
		if err != nil || !ok || !plan.Local || plan.URL == "" {
			t.Fatalf("local playback plan: %+v %v %v", plan, ok, err)
		}
	}
	if !found {
		t.Fatal("existing video was not registered")
	}
}