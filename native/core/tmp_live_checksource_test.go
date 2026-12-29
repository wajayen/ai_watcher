//go:build liveadult

package core

import (
	"context"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

func TestLiveCheckSourcePlaybackHanime1(t *testing.T) {
	runCheckSourcePlayback(t, sourceHanime1)
}

func TestLiveCheckSourcePlaybackAVBebe(t *testing.T) {
	runCheckSourcePlayback(t, sourceAVBebe)
}

func runCheckSourcePlayback(t *testing.T, source string) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: source, Page: 1, Force: true})
	if err != nil {
		t.Fatalf("%s catalog: %v", source, err)
	}
	if len(page.Items) == 0 {
		t.Fatalf("%s catalog empty", source)
	}
	item := page.Items[0]
	fail := engine.checkSource(ctx, source, item, true)
	engine.mu.Lock()
	rec := engine.sourceRecords[source]
	engine.mu.Unlock()
	t.Logf("%s item=%q fail=%v state=%s", source, item.Title, fail, rec.Health.State)
	for _, s := range rec.Health.Steps {
		t.Logf("step id=%s name=%s state=%s http=%d host=%q ms=%d msg=%q", s.ID, s.Name, s.State, s.HTTPStatus, s.Host, s.ElapsedMS, s.Message)
	}
	id := item.ID
	if strings.Contains(id, ":") {
		id = id[strings.Index(id, ":")+1:]
	}
	_, chapters, cerr := engine.downloader.GetHuangguoChapters(ctx, source, id)
	if cerr != nil {
		t.Logf("%s chapters error: %v", source, cerr)
		return
	}
	plan, rerr := engine.nativeResolve(ctx, nativeInput{Source: source, Drama: item, Chapter: chapters[0], Index: 1, Force: true})
	if rerr != nil {
		t.Logf("%s nativeResolve error: %v", source, rerr)
		return
	}
	t.Logf("%s plan url=%q mime=%q qualities=%v", source, plan.URL, plan.MimeType, plan.Qualities)
	req, _ := http.NewRequestWithContext(ctx, http.MethodGet, plan.URL, nil)
	req.Header.Set("Range", "bytes=0-8192")
	req.Header.Set("User-Agent", userAgent)
	resp, perr := http.DefaultClient.Do(req)
	if perr != nil {
		t.Logf("%s stream probe error: %v", source, perr)
		return
	}
	defer resp.Body.Close()
	head, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
	t.Logf("%s stream probe status=%d ctype=%q head=%q", source, resp.StatusCode, resp.Header.Get("Content-Type"), string(head[:min(64, len(head))]))
}