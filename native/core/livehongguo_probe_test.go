//go:build livehongguo

package core

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestLiveHongguoPlaybackChain(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	d := engine.downloader
	orig := d.client.Transport
	d.client.Transport = &hongguoTraceTransport{inner: orig, t: t}
	dramas, err := d.fetchHongguoDramas(ctx)
	if err != nil || len(dramas) == 0 {
		t.Fatalf("catalog: err=%v count=%d", err, len(dramas))
	}
	var seriesID string
	for _, drama := range dramas {
		if hongguoNumericID.MatchString(strings.TrimSpace(drama.SourceID)) {
			seriesID = strings.TrimSpace(drama.SourceID)
			t.Logf("picked series %s title=%s", seriesID, drama.Title)
			break
		}
	}
	if seriesID == "" {
		t.Fatalf("no numeric series id among %d dramas", len(dramas))
	}
	_, chapters, err := d.fetchHongguoChapters(ctx, seriesID)
	if err != nil || len(chapters) == 0 {
		t.Fatalf("chapters: err=%v count=%d", err, len(chapters))
	}
	videoID := strings.TrimPrefix(chapters[0].VideoURL, "hongguo-cenc://")
	t.Logf("videoID=%s chapter=%s", videoID, chapters[0].Title)
	if media, err := d.resolveHongguoOpenHGMedia(ctx, videoID); err == nil {
		t.Logf("openhg OK url=%s", media.URL)
	} else {
		t.Logf("openhg FAIL: %v", err)
	}
	if media, err := d.resolveHongguoAppMedia(ctx, videoID); err == nil {
		t.Logf("app OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("app FAIL: %v", err)
	}
	if media, err := d.resolveHongguoWebMedia(ctx, seriesID, videoID); err == nil {
		t.Logf("web OK url=%s", media.URL)
	} else {
		t.Logf("web FAIL: %v", err)
	}
	if media, err := d.resolveHongguoPlaybackAPI(ctx, seriesID, videoID); err == nil {
		t.Logf("playbackapi OK url=%s", media.URL)
	} else {
		t.Logf("playbackapi FAIL: %v", err)
	}
	task := Task{DramaID: sourceHongguo + ":" + seriesID, Chapter: chapters[0], Index: 0, Total: len(chapters)}
	if media, err := d.resolveHongguoMedia(ctx, task); err == nil {
		t.Logf("full chain OK url=%s", media.URL)
	} else {
		t.Logf("full chain FAIL: %v", err)
	}
}

type hongguoTraceTransport struct {
	inner http.RoundTripper
	t     *testing.T
}

func (tr *hongguoTraceTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	start := time.Now()
	resp, err := tr.inner.RoundTrip(req)
	status := "-"
	if resp != nil {
		status = resp.Status
	}
	tr.t.Logf("roundtrip %s %s elapsed=%s status=%s err=%v", req.Method, req.URL.String(), time.Since(start), status, err)
	if resp != nil && strings.Contains(req.URL.Host, "fqnovel") || strings.Contains(req.URL.Host, "snssdk") {
		buf := &bytes.Buffer{}
		tee := io.TeeReader(resp.Body, buf)
		resp.Body = io.NopCloser(tee)
		tr.t.Logf("body[%s]: %s", req.URL.Path, truncate(buf.String(), 6000))
	}
	return resp, err
}

