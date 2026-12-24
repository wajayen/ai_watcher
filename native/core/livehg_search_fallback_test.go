package core

import (
	"context"
	"testing"
	"time"
)

func TestLiveHgSearchAppFallback(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	d := engine.downloader
	if _, err := d.registerHongguoDevice(ctx); err != nil {
		t.Fatalf("device register: %v", err)
	}
	const keyword = "一纸休书后，我手握空间带娘家致富"
	appDramas, err := d.fetchHongguoSearchAppPage(ctx, keyword)
	t.Logf("app search direct: err=%v count=%d", err, len(appDramas))
	for _, drama := range appDramas {
		t.Logf("drama id=%s title=%s", drama.ID, drama.DisplayTitle())
	}
	entry, err := d.fetchHongguoSearch(ctx, keyword)
	if err != nil {
		t.Fatalf("search: %v", err)
	}
	if len(entry.Dramas) == 0 {
		t.Fatalf("search returned 0 dramas for %q", keyword)
	}
	t.Logf("search ok: total=%d limited=%v warning=%q first=%s", entry.Total, entry.Limited, entry.Warning, entry.Dramas[0].DisplayTitle())
}
