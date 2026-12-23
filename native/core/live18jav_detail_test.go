//go:build live18jav

package core

import (
	"context"
	"regexp"
	"testing"
	"time"
)

func TestLive18JavDetailMedia(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Minute)
	defer cancel()
	catalog, err := engine.nativeCatalog(ctx, nativeInput{Source: source18JAV, Page: 1, Force: true})
	if err != nil || len(catalog.Items) == 0 {
		t.Fatalf("catalog err=%v items=%d", err, len(catalog.Items))
	}
	id := catalog.Items[0].SourceID
	t.Logf("sourceID=%q title=%q", id, catalog.Items[0].Title)
	page := "https://18jav.tv/videos/" + id + "/"
	body, err := engine.downloader.fetchProviderText(ctx, page, "https://18jav.tv/")
	if err != nil {
		t.Logf("fetch err=%v", err)
	} else {
		t.Logf("bodyLen=%d", len(body))
		for _, cand := range jav18Site.mediaCandidates(body, page) {
			t.Logf("site candidate url=%s", cand.URL)
		}
	}
	u := newEdgeUnlocker(mustTempDir(t))
	raw, err := u.fetchPage(ctx, page)
	if err != nil {
		t.Logf("edge err=%v", err)
		return
	}
	t.Logf("edge htmlLen=%d", len(raw))
	for _, re := range []*regexp.Regexp{
		regexp.MustCompile("(?i)https?://[^\"'\\s<>]*hshdkshd\\.com[^\"'\\s<>]*"),
		regexp.MustCompile("(?i)https?://[^\"'\\s<>]+\\.m3u8[^\"'\\s<>]*"),
		regexp.MustCompile("(?i)https?://[^\"'\\s<>]+\\.mp4[^\"'\\s<>]*"),
	} {
		seen := map[string]bool{}
		for _, m := range re.FindAllString(raw, -1) {
			if !seen[m] {
				seen[m] = true
				t.Logf("match %s", m)
			}
			if len(seen) >= 14 {
				break
			}
		}
	}
}
