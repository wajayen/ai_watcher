//go:build liveadult

package core

import (
	"context"
	"testing"
	"time"
)

func TestLiveHanime1Stream(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceHanime1, Page: 1, Force: true})
	if err != nil {
		t.Fatalf("catalog: %v", err)
	}
	if len(page.Items) == 0 {
		t.Fatal("catalog empty")
	}
	item := page.Items[0]
	t.Logf("item=%+v", item)
	detailPage, body, err := SiteHanime1.fetchPage(ctx, d, item.SourceID)
	if err != nil {
		t.Fatalf("detail: %v", err)
	}
	t.Logf("detail url=%s len=%d", detailPage, len(body))
	var media providerMedia
	if SiteHanime1.playback != nil {
		media, err = SiteHanime1.playback(ctx, d, SiteHanime1, detailPage, body)
	} else {
		cands := SiteHanime1.mediaCandidates(body, detailPage)
		t.Logf("candidates=%d", len(cands))
		for _, c := range cands {
			t.Logf("candidate=%q", c.URL)
		}
		media, err = SiteHanime1.resolveMedia(ctx, d, cands)
	}
	if err != nil {
		t.Fatalf("playback: %v", err)
	}
	t.Logf("resolved=%q mime=%q variants=%d", media.URL, media.MimeType, len(media.Variants))
}

func TestLiveAVBebeStream(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceAVBebe, Page: 1, Force: true})
	if err != nil {
		t.Fatalf("catalog: %v", err)
	}
	if len(page.Items) == 0 {
		t.Fatal("catalog empty")
	}
	item := page.Items[0]
	t.Logf("item=%+v cover=%q", item, item.Cover)
	detailPage, body, err := avbebeSite.fetchPage(ctx, d, item.SourceID)
	if err != nil {
		t.Fatalf("detail: %v", err)
	}
	t.Logf("detail url=%s len=%d", detailPage, len(body))
	media, err := avbebeSite.resolveMedia(ctx, d, avbebeSite.mediaCandidates(body, detailPage))
	if err != nil {
		t.Fatalf("playback: %v", err)
	}
	t.Logf("resolved=%q mime=%q variants=%d", media.URL, media.MimeType, len(media.Variants))
}
