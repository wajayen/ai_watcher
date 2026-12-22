//go:build live18jav

package core

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"testing"
	"time"


)

func TestLive18JavEdgeDebug(t *testing.T) {
	u := newEdgeUnlocker(mustTempDir(t))
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	if err := u.ensureBrowser(ctx); err != nil {
		t.Fatalf("ensureBrowser: %v", err)
	}
	t.Logf("browser up at port %d path %s", u.port, u.wsPath)
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		t.Fatalf("dialCDP: %v", err)
	}
	defer conn.close()
	_ = conn.call(ctx, "Page.enable", nil)
	_ = conn.call(ctx, "Network.enable", nil)
	_ = conn.call(ctx, "Page.navigate", map[string]any{"url": "https://18jav.tv/"})
	for i := 0; i < 20; i++ {
		time.Sleep(4 * time.Second)
		cookies, _ := conn.cookies(ctx, "https://18jav.tv/")
		href, html := conn.evalPage(ctx)
		t.Logf("poll %d href=%q cf=%v htmlLen=%d challenge=%v", i, href, hasCFClearance(cookies), len(html),
			contains(html, "Just a moment") || contains(html, "chl_page") || contains(html, "正在執行安全驗證"))
		if hasCFClearance(cookies) && len(html) > 5000 {
			break
		}
	}
}

func (c *cdpConn) evalPage(ctx context.Context) (string, string) {
	raw, err := c.evaluate(ctx, `JSON.stringify({href: location.href, html: document.documentElement ? document.documentElement.outerHTML : ""})`)
	if err != nil {
		return "", ""
	}
	var page struct {
		Href string `json:"href"`
		HTML string `json:"html"`
	}
	if json.Unmarshal([]byte(raw), &page) != nil {
		return "", ""
	}
	return page.Href, page.HTML
}

func contains(s, sub string) bool {
	return len(s) >= len(sub) && (fmt.Sprintf("%s", s) != "" && indexOf(s, sub) >= 0)
}

func indexOf(s, sub string) int {
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			return i
		}
	}
	return -1
}

func countOf(s, sub string) int {
	count := 0
	for i := 0; i+len(sub) <= len(s); i++ {
		if s[i:i+len(sub)] == sub {
			count++
		}
	}
	return count
}

func mustTempDir(t *testing.T) string {
	dir, err := os.MkdirTemp("", "aiwatcher18jav")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	return dir
}
