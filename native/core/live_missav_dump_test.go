
//go:build livemissavdiag

package core

import (
	"context"
	"os"
	"testing"
	"time"
)

func TestLiveMissavHTMLDump(t *testing.T) {
	u := newEdgeUnlocker(mustTempDir(t))
	u.SetAcceptGeneric()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	html, err := u.fetchPage(ctx, "https://missav.ws/")
	t.Logf("err=%v len=%d", err, len(html))
	if html != "" {
		os.WriteFile("C:/Users/waja/AppData/Local/Temp/missav_home.html", []byte(html), 0644)
		site := missavSite
		items := site.parseCatalog(html)
		t.Logf("parseCatalog items=%d", len(items))
		for i, it := range items { if i < 5 { t.Logf("item %+v", it) } }
	}
}
