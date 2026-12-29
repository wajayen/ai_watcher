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
func TestLiveHayavStream(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: sourceHayav, Page: 1, Force: true})
	if err != nil {
		t.Fatalf("catalog: %v", err)
	}
	if len(page.Items) == 0 {
		t.Fatal("catalog empty")
	}
	item := page.Items[0]
	t.Logf("item=%+v", item)
	detailPage, body, err := SiteHayav.fetchPage(ctx, d, item.SourceID)
	if err != nil {
		t.Fatalf("detail: %v", err)
	}
	t.Logf("detail url=%s len=%d", detailPage, len(body))
	media, err := SiteHayav.playback(ctx, d, SiteHayav, detailPage, body)
	if err != nil {
		t.Fatalf("playback: %v", err)
	}
	t.Logf("resolved=%q mime=%q variants=%d", media.URL, media.MimeType, len(media.Variants))
}

func TestLiveTnmrM3u8Direct(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	target := "https://fzsh6pi8c8ha.tnmr.org/hls2/03/05017/8fr01mtrmjyz_h/master.m3u8?t=psw0AkJzTHlSw-_qcOJK7bPq6FvzpXEB8KEQ9qM8CJg&s=1798530392&e=28800&f=25088345&i=0.3&sp=0"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		t.Fatal(err)
	}
	mediaRequestHeaders(req, "https://hayav.com/video/chinese-subtitles/dasd-648uc/")
	resp, err := d.doMediaRequest(req)
	if err != nil {
		t.Fatalf("direct m3u8: %v", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<12))
	t.Logf("status=%d body=%q", resp.StatusCode, string(body))
	if resp.StatusCode != 200 {
		t.Fatalf("m3u8 直取失敗 status=%d", resp.StatusCode)
	}
}
func TestLiveTnmrBrowserTransport(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	tr, ok := d.client.Transport.(*huangguoBrowserTransport)
	if !ok {
		t.Fatalf("transport=%T", d.client.Transport)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	target := "https://fzsh6pi8c8ha.tnmr.org/hls2/03/05017/8fr01mtrmjyz_h/master.m3u8?t=psw0AkJzTHlSw-_qcOJK7bPq6FvzpXEB8KEQ9qM8CJg&s=1798530392&e=28800&f=25088345&i=0.3&sp=0"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		t.Fatal(err)
	}
	mediaRequestHeaders(req, "https://hayav.com/video/chinese-subtitles/dasd-648uc/")
	resp, err := tr.RoundTrip(req)
	if err != nil {
		t.Fatalf("browser transport: %v", err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<12))
	t.Logf("status=%d body=%q", resp.StatusCode, string(body))
	if resp.StatusCode != 200 || !strings.Contains(string(body), "#EXTM3U") {
		t.Fatalf("browser transport 未取到 m3u8 status=%d", resp.StatusCode)
	}
}
func TestLiveTnmrEdgeNavigate(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	u := newEdgeUnlocker(d.cfg.dataDir)
	if !u.available() {
		t.Skip("edge unavailable")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	if err := u.ensureBrowser(ctx); err != nil {
		t.Fatal(err)
	}
	defer u.shutdown()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.close()
	target := "https://fzsh6pi8c8ha.tnmr.org/hls2/03/05017/8fr01mtrmjyz_h/master.m3u8?t=psw0AkJzTHlSw-_qcOJK7bPq6FvzpXEB8KEQ9qM8CJg&s=1798530392&e=28800&f=25088345&i=0.3&sp=0"
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": target}); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(20 * time.Second)
	var text string
	for time.Now().Before(deadline) {
		text, _ = conn.evaluate(ctx, `(()=>{try{return document.body?document.body.innerText:"";}catch(e){return "";}})()`)
		if strings.Contains(text, "#EXTM3U") {
			break
		}
		time.Sleep(2 * time.Second)
	}
	raw, _ := conn.evaluate(ctx, `JSON.stringify({href:location.href,html:document.documentElement.outerHTML.slice(0,500)})`); t.Logf("navigated body len=%d head=%q raw=%q", len(text), text[:min(200, len(text))], raw)
	if !strings.Contains(text, "#EXTM3U") {
		t.Fatal("Edge 導航 tnmr.org m3u8 未取得播放清單")
	}
	// 頁內 fetch 同 URL（從 hayav.com 上下文）
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": "https://hayav.com/video/chinese-subtitles/dasd-648uc/"}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(8 * time.Second)
	expr := `(async()=>{try{const response=await fetch("` + target + `");if(!response.ok)return "http "+response.status;return await response.text();}catch(e){return "err:"+e.message;}})()`
	fb, err := conn.evaluate(ctx, expr)
	t.Logf("inpage fetch from hayav.com: err=%v body=%q", err, fb[:min(300, len(fb))])
}
func TestLiveTnmrEmbedInPageFetch(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	u := newEdgeUnlocker(d.cfg.dataDir)
	if !u.available() {
		t.Skip("edge unavailable")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Minute)
	defer cancel()
	if err := u.ensureBrowser(ctx); err != nil {
		t.Fatal(err)
	}
	defer u.shutdown()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.close()
	detail := "https://hayav.com/video/chinese-subtitles/dasd-648uc/"
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": detail}); err != nil {
		t.Fatal(err)
	}
	time.Sleep(10 * time.Second)
	iframeRaw, err := conn.evaluate(ctx, `(()=>{try{const f=document.querySelector("iframe[src*=tnmr],iframe[src*=lplaylu],iframe[src*=embed]");return f?f.src:"";}catch(e){return "err:"+e.message;}})()`)
	t.Logf("iframe=%q err=%v", iframeRaw, err)
	if strings.HasPrefix(iframeRaw, "http") {
		if err := conn.call(ctx, "Page.navigate", map[string]any{"url": iframeRaw}); err != nil {
			t.Fatal(err)
		}
		time.Sleep(12 * time.Second)
	}
	m3u8 := "https://fzsh6pi8c8ha.tnmr.org/hls2/03/05017/8fr01mtrmjyz_h/master.m3u8?t=psw0AkJzTHlSw-_qcOJK7bPq6FvzpXEB8KEQ9qM8CJg&s=1798530392&e=28800&f=25088345&i=0.3&sp=0"
	expr := `(async()=>{try{const response=await fetch("` + m3u8 + `",{headers:{"Range":"bytes=0-2000"}});if(!response.ok)return "http "+response.status;return await response.text();}catch(e){return "err:"+e.message;}})()`
	fb, err := conn.evaluate(ctx, expr)
	t.Logf("inpage fetch len=%d head=%q err=%v", len(fb), fb[:min(300, len(fb))], err)
	if !strings.Contains(fb, "#EXTM3U") && !strings.Contains(fb, "EXT") {
		t.Fatal("頁內 fetch 未取到 m3u8")
	}
}