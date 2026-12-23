//go:build livebestjavporn

package core

import (
	"context"
	"testing"
	"time"
)

func TestLiveBestjavpornStream(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	start := time.Now()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceBestjavporn, Page: 1, Force: true})
	if err != nil {
		t.Fatalf("catalog: %v", err)
	}
	if len(page.Items) == 0 {
		t.Fatal("catalog empty")
	}
	item := page.Items[0]
	t.Logf("catalog elapsed=%s items=%d first=%+v", time.Since(start), len(page.Items), item)
	detailPage, body, err := SiteBestjavporn.fetchPage(ctx, d, item.SourceID)
	if err != nil {
		t.Fatalf("detail: %v", err)
	}
	t.Logf("detail url=%s len=%d", detailPage, len(body))
	candidates := SiteBestjavporn.mediaCandidates(body, detailPage)
	if len(candidates) == 0 {
		t.Fatal("no media candidates")
	}
	media, err := d.resolvePlaylistCandidates(ctx, candidates)
	if err != nil {
		t.Fatalf("resolve: %v", err)
	}
	t.Logf("resolved=%q", media.URL)
}
