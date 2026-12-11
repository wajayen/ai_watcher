package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func namingFixture(t *testing.T, index int, extension string) (*nativeDownloads, *nativeDownloadRecord) {
	t.Helper()
	manager := &nativeDownloads{root: t.TempDir(), jobs: map[string]*nativeDownloadRecord{}}
	drama := nativeDrama{ID: "hongguo:naming", Source: sourceHongguo, Title: "萬妖圖錄第一季"}
	record := &nativeDownloadRecord{nativeDownloadJob: nativeDownloadJob{ID: nativeDownloadID(drama.ID, index), Drama: drama, Index: index, State: "completed", Bytes: 3}, File: "media" + extension}
	if extension == ".m3u8" {
		record.File = "index.m3u8"
	}
	manager.jobs[record.ID] = record
	return manager, record
}

func TestDownloadNamedMigrationKeepsSiblingEpisodes(t *testing.T) {
	manager, first := namingFixture(t, 1, ".mp4")
	second := *first
	second.Index = 2
	second.ID = nativeDownloadID(first.Drama.ID, 2)
	manager.jobs[second.ID] = &second
	for _, record := range manager.jobs {
		directory := manager.jobDirectory(record.nativeDownloadJob)
		if err := os.MkdirAll(directory, 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(directory, record.File), []byte("mp4"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := manager.migrateDownloadNames(); err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"1.mp4", "2.mp4"} {
		if body, err := os.ReadFile(filepath.Join(manager.root, first.Drama.Title, name)); err != nil || string(body) != "mp4" {
			t.Fatalf("%s: %q %v", name, body, err)
		}
	}
	if !manager.localFilesValid(*first) || !manager.localFilesValid(second) {
		t.Fatal("migrated playback rejected")
	}
	if err := manager.removeJobFiles(first.nativeDownloadJob); err != nil {
		t.Fatal(err)
	}
	if !manager.localFilesValid(second) {
		t.Fatal("deleting first episode removed second episode")
	}
}

func TestDownloadNamedMigrationResumesAfterPublication(t *testing.T) {
	manager, record := namingFixture(t, 1, ".mp4")
	folder := record.Drama.Title + "/.episodes/1"
	directory := filepath.Join(manager.root, filepath.FromSlash(folder))
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(manager.root, record.Drama.Title, "1.mp4"), []byte("mp4"), 0600); err != nil {
		t.Fatal(err)
	}
	moves := []nativeDownloadNamingMove{{ID: record.ID, Folder: folder, Entry: "media.mp4", Publish: true}}
	data, _ := json.Marshal(moves)
	if err := os.WriteFile(filepath.Join(manager.root, ".download-naming.json"), data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := manager.migrateDownloadNames(); err != nil {
		t.Fatal(err)
	}
	if !manager.localFilesValid(*record) || record.File != "1.mp4" {
		t.Fatal("published episode was not recovered")
	}
	if _, err := os.Stat(filepath.Join(manager.root, ".download-naming.json")); !os.IsNotExist(err) {
		t.Fatal("migration journal retained after commit")
	}
}

func TestDownloadNamedHLSKeepsRelativeVariantsAndKeys(t *testing.T) {
	manager, record := namingFixture(t, 1, ".m3u8")
	directory := manager.jobDirectory(record.nativeDownloadJob)
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	files := map[string]string{
		"index.m3u8":            "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\naaaaaaaaaaaaaaaa.m3u8\n",
		"aaaaaaaaaaaaaaaa.m3u8": "#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"bbbbbbbbbbbbbbbb.key\"\n#EXTINF:10,\ncccccccccccccccc.ts\n#EXT-X-ENDLIST\n",
		"bbbbbbbbbbbbbbbb.key":  "1234567890123456", "cccccccccccccccc.ts": "synthetic",
	}
	for name, body := range files {
		if err := os.WriteFile(filepath.Join(directory, name), []byte(body), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := manager.migrateDownloadNames(); err != nil {
		t.Fatal(err)
	}
	if !manager.localFilesValid(*record) {
		t.Fatal("relative HLS variants or keys rejected")
	}
	body, err := os.ReadFile(filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File))
	if err != nil || !strings.Contains(string(body), ".episodes/1/aaaaaaaaaaaaaaaa.m3u8") {
		t.Fatal("public HLS entry was not rewritten")
	}
}

func TestDownloadNamedFoldersDoNotOverwriteExistingTitles(t *testing.T) {
	manager, record := namingFixture(t, 1, ".mp4")
	if err := os.MkdirAll(filepath.Join(manager.root, record.Drama.Title), 0700); err != nil {
		t.Fatal(err)
	}
	if err := manager.assignNamedFolder(&record.nativeDownloadJob); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(record.Folder, record.Drama.Title+" (2)/") || !nativeDownloadNamedFolder(record.nativeDownloadJob) {
		t.Fatal(record.Folder)
	}
	if nativeDownloadTitle("../CON:foo") == "../CON:foo" {
		t.Fatal("unsafe title retained")
	}
}

func TestDownloadTitleLimitsMultibyteNames(t *testing.T) {
	title := nativeDownloadTitle(strings.Repeat("😀", 100))
	if len(title) > 180 || title == "" {
		t.Fatal("multibyte title exceeds filename budget")
	}
}
