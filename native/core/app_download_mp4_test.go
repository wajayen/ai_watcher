package core

import (
	"encoding/binary"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func syntheticMP4Container() []byte {
	var body []byte
	for _, atom := range []string{"ftyp", "moov", "mdat"} {
		header := make([]byte, 8)
		binary.BigEndian.PutUint32(header[:4], 12)
		copy(header[4:], atom)
		body = append(body, header...)
		body = append(body, []byte("data")...)
	}
	return body
}

func TestMP4ContainerRejectsTruncation(t *testing.T) {
	file := filepath.Join(t.TempDir(), "clip.mp4")
	body := syntheticMP4Container()
	if err := os.WriteFile(file, body[:len(body)-1], 0600); err != nil {
		t.Fatal(err)
	}
	if _, _, err := nativeMP4Digest(file); err == nil {
		t.Fatal("truncated container accepted")
	}
}

func TestMP4DigestReadsReadOnlyFile(t *testing.T) {
	file := filepath.Join(t.TempDir(), "readonly.mp4")
	if err := os.WriteFile(file, syntheticMP4Container(), 0444); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(file, 0600) })
	size, digest, err := nativeMP4Digest(file)
	if err != nil {
		t.Fatalf("expected read-only MP4 digest to succeed, got %v", err)
	}
	if size != int64(len(syntheticMP4Container())) || len(digest) != 64 {
		t.Fatalf("unexpected size/digest: size=%d digest=%q", size, digest)
	}
}

func TestMP4PublicationKeepsRawUntilCommittedCleanup(t *testing.T) {
	for _, extension := range []string{".mp4", ".m3u8"} {
		t.Run(extension, func(t *testing.T) {
			manager, record := namingFixture(t, 1, extension)
			if err := manager.assignNamedFolder(&record.nativeDownloadJob); err != nil {
				t.Fatal(err)
			}
			directory := manager.jobDirectory(record.nativeDownloadJob)
			if err := os.MkdirAll(directory, 0700); err != nil {
				t.Fatal(err)
			}
			record.File = nativeDownloadEntry(record.nativeDownloadJob, record.File)
			original := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
			if err := os.WriteFile(original, []byte("raw-original"), 0600); err != nil {
				t.Fatal(err)
			}
			token := strings.Repeat("a", 32)
			temporary := manager.mp4Temporary(record.nativeDownloadJob, token)
			if err := os.WriteFile(temporary, syntheticMP4Container(), 0600); err != nil {
				t.Fatal(err)
			}
			size, digest, err := nativeMP4Digest(temporary)
			if err != nil {
				t.Fatal(err)
			}
			next := *record
			next.File = nativeDownloadEntry(record.nativeDownloadJob, "media.mp4")
			next.MP4Ready = true
			next.MP4Token = token
			commit := nativeMP4Commit{DecodeVerified: true, Token: token, Input: record.File, Temp: filepath.Base(temporary), Size: size, Digest: digest, Record: next}
			if !validMP4Commit(commit, *record) {
				t.Fatal("valid commit rejected")
			}
			if err := manager.promoteMP4(commit, false); err != nil {
				t.Fatal(err)
			}
			preserved := original
			if extension == ".mp4" {
				preserved = filepath.Join(directory, ".mp4-previous.mp4")
			}
			if data, err := os.ReadFile(preserved); err != nil || string(data) != "raw-original" {
				t.Fatal("raw media discarded before index commit")
			}
			if err := manager.promoteMP4(commit, false); err != nil {
				t.Fatal("publication not idempotent", err)
			}
			manager.cleanMP4(commit)
			if _, _, err := nativeMP4Digest(filepath.Join(manager.namedDirectory(record.nativeDownloadJob), next.File)); err != nil {
				t.Fatal("cleanup removed finished MP4", err)
			}
		})
	}
}

func TestMP4StagedCorruptionDoesNotReplaceRaw(t *testing.T) {
	manager, record := namingFixture(t, 1, ".mp4")
	if err := manager.assignNamedFolder(&record.nativeDownloadJob); err != nil {
		t.Fatal(err)
	}
	directory := manager.jobDirectory(record.nativeDownloadJob)
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	record.File = nativeDownloadEntry(record.nativeDownloadJob, "media.mp4")
	target := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
	if err := os.WriteFile(target, []byte("original"), 0600); err != nil {
		t.Fatal(err)
	}
	token := strings.Repeat("b", 32)
	temporary := manager.mp4Temporary(record.nativeDownloadJob, token)
	if err := os.WriteFile(temporary, syntheticMP4Container(), 0600); err != nil {
		t.Fatal(err)
	}
	size, digest, err := nativeMP4Digest(temporary)
	if err != nil {
		t.Fatal(err)
	}
	next := *record
	next.MP4Ready = true
	next.MP4Token = token
	commit := nativeMP4Commit{DecodeVerified: true, Token: token, Input: record.File, Temp: filepath.Base(temporary), Size: size, Digest: digest, Record: next}
	if err := os.WriteFile(temporary, []byte("corrupt"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := manager.promoteMP4(commit, false); err == nil {
		t.Fatal("corrupt staged MP4 accepted")
	}
	if data, err := os.ReadFile(target); err != nil || string(data) != "original" {
		t.Fatal("raw media overwritten")
	}
}

func TestLegacyMP4JournalRequiresFullDecodeBeforeCleanup(t *testing.T) {
	manager, record := namingFixture(t, 1, ".m3u8")
	if err := manager.assignNamedFolder(&record.nativeDownloadJob); err != nil {
		t.Fatal(err)
	}
	directory := manager.jobDirectory(record.nativeDownloadJob)
	if err := os.MkdirAll(directory, 0700); err != nil {
		t.Fatal(err)
	}
	record.File = nativeDownloadEntry(record.nativeDownloadJob, record.File)
	original := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
	if err := os.WriteFile(original, []byte("raw-original"), 0600); err != nil {
		t.Fatal(err)
	}
	token := strings.Repeat("c", 32)
	temporary := manager.mp4Temporary(record.nativeDownloadJob, token)
	if err := os.WriteFile(temporary, syntheticMP4Container(), 0600); err != nil {
		t.Fatal(err)
	}
	size, digest, err := nativeMP4Digest(temporary)
	if err != nil {
		t.Fatal(err)
	}
	next := *record
	next.File = nativeDownloadEntry(record.nativeDownloadJob, "media.mp4")
	next.MP4Ready, next.MP4Token = true, token
	commit := nativeMP4Commit{Token: token, Input: record.File, Temp: filepath.Base(temporary), Size: size, Digest: digest, Record: next}
	data, _ := json.Marshal(commit)
	if err := os.WriteFile(manager.mp4Journal(record.nativeDownloadJob), data, 0600); err != nil {
		t.Fatal(err)
	}
	if err := manager.recoverDownloadMP4(); err != nil {
		t.Fatal(err)
	}
	if record.State != "processing" || record.MP4Ready {
		t.Fatal("legacy journal published without full decode")
	}
	for _, state := range []string{"paused", "failed"} {
		record.State = state
		if err := manager.recoverDownloadMP4(); err != nil {
			t.Fatal(err)
		}
		if record.State != state {
			t.Fatal("legacy recovery resumed a stopped job", state)
		}
	}
	for _, file := range []string{original, temporary, manager.mp4Journal(record.nativeDownloadJob)} {
		if _, err := os.Stat(file); err != nil {
			t.Fatal("unverified input removed", err)
		}
	}
}
