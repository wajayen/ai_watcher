//go:build live18jav

package core

import (
	"context"
	"testing"
	"time"
)

func TestLive18JavKeywords(t *testing.T) {
	u := newEdgeUnlocker(mustTempDir(t))
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	if err := u.ensureBrowser(ctx); err != nil {
		t.Fatal(err)
	}
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.close()
	_ = conn.call(ctx, "Page.enable", nil)
	_ = conn.call(ctx, "Network.enable", nil)
	_ = conn.call(ctx, "Page.navigate", map[string]any{"url": "https://18jav.tv/"})
	var html string
	for i := 0; i < 20; i++ {
		time.Sleep(3 * time.Second)
		href, pageHTML := conn.evalPage(ctx)
		challenge := indexOf(pageHTML, "Just a moment") >= 0 || indexOf(pageHTML, "chl_page") >= 0 || indexOf(pageHTML, "cf-mitigated") >= 0 || indexOf(pageHTML, "正在執行安全驗證") >= 0
		if len(pageHTML) > 50000 && !challenge {
			html = pageHTML
			t.Logf("poll %d href=%q htmlLen=%d", i, href, len(pageHTML))
			break
		}
		t.Logf("poll %d challenge=%v htmlLen=%d", i, challenge, len(pageHTML))
	}
	if html == "" {
		t.Fatal("no unlocked page")
	}
	for _, key := range []string{".m3u8", "hlsUrl", "videos_list_search_result", "/videos/", "list_videos", "video-card", "wp-content"} {
		t.Logf("key %q present=%v count=%d", key, indexOf(html, key) >= 0, countOf(html, key))
	}
}
