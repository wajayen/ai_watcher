package core

import (
	"bytes"
	"context"
	"encoding/base64"
	"os"
	"path/filepath"
	"testing"
)

func TestCoverSyncFetchInstall(t *testing.T) {
	dir := t.TempDir()
	cache := newNativeCoverCache(dir, &Downloader{})
	drama := nativeDrama{ID: "hongguo:probe001", Source: "hongguo", Cover: "https://cdn.example.com/cover.jpg"}
	data := []byte("\x89PNG\r\n\x1a\ncover-sync-probe")
	got, err := cache.coverSyncInstall(drama, data)
	if err != nil {
		t.Fatalf("install: %v", err)
	}
	if got["size"] != len(data) {
		t.Fatalf("size mismatch: %v", got["size"])
	}
	key, ok := got["key"].(string)
	if !ok || len(key) != 64 {
		t.Fatalf("invalid key: %v", got["key"])
	}
	saved, err := os.ReadFile(filepath.Join(dir, "covers-v1", key+".img"))
	if err != nil || !bytes.Equal(saved, data) {
		t.Fatalf("saved file mismatch: %v %v", err, saved)
	}
	fetch, err := cache.coverSyncFetch(context.Background(), drama)
	if err != nil {
		t.Fatalf("fetch: %v", err)
	}
	if fetch["found"] != true {
		t.Fatalf("expected cache hit: %v", fetch)
	}
	encoded, ok := fetch["data"].(string)
	if !ok {
		t.Fatalf("missing base64 payload: %v", fetch)
	}
	decoded, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil || !bytes.Equal(decoded, data) {
		t.Fatalf("decoded payload mismatch: %v %v", err, decoded)
	}
}

func TestCoverSyncInstallRejectsNonImage(t *testing.T) {
	dir := t.TempDir()
	cache := newNativeCoverCache(dir, &Downloader{})
	drama := nativeDrama{ID: "hongguo:probe002", Source: "hongguo", Cover: "https://cdn.example.com/cover.jpg"}
	if _, err := cache.coverSyncInstall(drama, []byte("not-an-image")); err == nil {
		t.Fatal("expected rejection for non-image payload")
	}
}
