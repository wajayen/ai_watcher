//go:build liveadult

package core

import (
	"context"
	"os"
	"testing"
	"time"
)

func TestDumpHanime1Detail(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil { t.Fatal(err) }
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceHanime1, Page: 1, Force: true})
	if err != nil { t.Fatalf("catalog: %v", err) }
	item := page.Items[0]
	detailPage, body, err := SiteHanime1.fetchPage(ctx, d, item.SourceID)
	if err != nil { t.Fatalf("detail: %v", err) }
	os.WriteFile(`C:\ai\code\ai_watcher\scripts\tmp_hanime1_detail.html`, []byte(body), 0644)
	t.Logf("saved %d bytes, page=%s", len(body), detailPage)
}

func TestDumpAVBebeDetail(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil { t.Fatal(err) }
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceAVBebe, Page: 1, Force: true})
	if err != nil { t.Fatalf("catalog: %v", err) }
	item := page.Items[0]
	detailPage, body, err := avbebeSite.fetchPage(ctx, d, item.SourceID)
	if err != nil { t.Fatalf("detail: %v", err) }
	os.WriteFile(`C:\ai\code\ai_watcher\scripts\tmp_avbebe_detail.html`, []byte(body), 0644)
	t.Logf("saved %d bytes, page=%s", len(body), detailPage)
}
