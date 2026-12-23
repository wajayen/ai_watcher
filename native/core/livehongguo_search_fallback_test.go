//go:build livehongguo

package core

import (
	"context"
	"strings"
	"testing"
	"time"
)

func TestLiveHongguoSearch444CatalogFallback(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	d := engine.downloader
	start := time.Now()
	entry, err := d.searchHongguoDramas(ctx, "一纸休书后")
	t.Logf("search entry dramas=%d warning=%q err=%v elapsed=%v", len(entry.Dramas), entry.Warning, err, time.Since(start))

	engine.mu.Lock()
	engine.catalogs[sourceHongguo] = []nativeDrama{
		{MetadataSchema: 1, ID: providerDramaID(sourceHongguo, "9001"), Source: sourceHongguo, SourceID: "9001", Title: "一纸休书后，我手握空间带娘家致富"},
		{MetadataSchema: 1, ID: providerDramaID(sourceHongguo, "9002"), Source: sourceHongguo, SourceID: "9002", Title: "完全无关的剧名"},
	}
	engine.mu.Unlock()

	page, err := newHongguoProviderAdapter().search(ctx, engine, "一纸休书后", 1)
	t.Logf("adapter page items=%d warning=%q err=%v", len(page.Items), page.Warning, err)
	if err != nil && len(page.Items) == 0 {
		t.Fatalf("search returned no items and failed: %v", err)
	}
	if len(page.Items) == 0 {
		t.Fatal("catalog fallback returned no items for keyword match")
	}
	if len(page.Items) == 0 {
		t.Fatal("adapter search returned no items")
	}
	if entry.Dramas == nil && len(page.Items) == 0 {
		t.Fatal("catalog fallback not triggered")
	}
	if !strings.Contains(page.Warning, "444") && !strings.Contains(page.Warning, "本地剧库缓存名称匹配") {
		t.Fatalf("warning missing risk-control or catalog fallback hint: %q", page.Warning)
	}
	t.Logf("top item=%s rank=%d", page.Items[0].DisplayTitle(), hongguoTitleSearchRank(page.Items[0].DisplayTitle(), "一纸休书后"))
}
