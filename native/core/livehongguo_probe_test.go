//go:build livehongguo

package core

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestLiveHongguoPlaybackChain(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Minute)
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
	if target := strings.TrimSpace(os.Getenv("HONGGUO_TITLE")); target != "" {
		for _, drama := range dramas {
			if strings.Contains(drama.Title, target) {
				if id := strings.TrimSpace(drama.SourceID); id != "" {
					seriesID = id
					t.Logf("target series %s title=%s", seriesID, drama.Title)
					break
				}
			}
		}
	}
	_, chapters, err := d.fetchHongguoChapters(ctx, seriesID)
	if err != nil || len(chapters) == 0 {
		t.Fatalf("chapters: err=%v count=%d", err, len(chapters))
	}
	index := 0
	if raw := strings.TrimSpace(os.Getenv("HONGGUO_CHAPTER_INDEX")); raw != "" {
		if n, parseErr := strconv.Atoi(raw); parseErr == nil && n >= 0 && n < len(chapters) {
			index = n
		}
	}
	chapter := chapters[index]
	videoID := strings.TrimPrefix(chapter.VideoURL, "hongguo-cenc://")
	t.Logf("videoID=%s chapter=%s index=%d/%d", videoID, chapter.Title, index, len(chapters))
	if media, err := d.resolveHongguoOpenHGMedia(ctx, videoID); err == nil {
		t.Logf("openhg OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("openhg FAIL: %v", err)
	}
	if media, err := d.resolveHongguoAppMedia(ctx, videoID); err == nil {
		t.Logf("app OK url=%s quality=%d variants=%d", media.URL, media.Quality, len(media.Variants))
		for _, variant := range media.Variants {
			t.Logf("  variant quality=%d url=%s", variant.Quality, variant.URL)
		}
	} else {
		t.Logf("app FAIL: %v", err)
	}
	if media, err := d.resolveHongguoWebMedia(ctx, seriesID, videoID); err == nil {
		t.Logf("web OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("web FAIL: %v", err)
	}
	if media, err := d.resolveHongguoPlaybackAPI(ctx, seriesID, videoID); err == nil {
		t.Logf("playbackapi OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("playbackapi FAIL: %v", err)
	}
	if media, err := d.resolveHongguoV5Playback(ctx, seriesID, videoID); err == nil {
		t.Logf("v5 OK url=%s quality=%d variants=%d", media.URL, media.Quality, len(media.Variants))
	} else {
		t.Logf("v5 FAIL: %v", err)
	}
	task := Task{DramaID: sourceHongguo + ":" + seriesID, Chapter: chapter, Index: index, Total: len(chapters)}
	raceStart := time.Now()
	if media, err := d.resolveHongguoMedia(ctx, task); err == nil {
		t.Logf("full chain OK elapsed=%s url=%s quality=%d variants=%d", time.Since(raceStart), media.URL, media.Quality, len(media.Variants))
	} else {
		t.Logf("full chain FAIL elapsed=%s err=%v", time.Since(raceStart), err)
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
	if resp != nil && (strings.Contains(req.URL.Host, "fqnovel") || strings.Contains(req.URL.Host, "snssdk") || strings.Contains(req.URL.Host, "douyinvod") || strings.Contains(req.URL.Host, "999888456")) {
		buf := &bytes.Buffer{}
		tee := io.TeeReader(resp.Body, buf)
		resp.Body = io.NopCloser(tee)
		text := truncate(buf.String(), 24000)
		if pretty, prettyErr := prettyJSONText(text); prettyErr == nil {
			text = pretty
		}
		tr.t.Logf("body[%s]: %s", req.URL.Path, text)
	}
	return resp, err
}

func prettyJSONText(raw string) (string, error) {
	var value any
	if err := json.Unmarshal([]byte(raw), &value); err != nil {
		return "", err
	}
	out, err := json.MarshalIndent(value, "", "  ")
	if err != nil {
		return "", err
	}
	return string(out), nil
}
