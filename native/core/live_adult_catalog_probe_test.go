//go:build liveadult

package core

import (
	"context"
	"strings"
	"testing"
	"time"
)

func TestLiveAdultCatalogProbe(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	u := newEdgeUnlocker(mustTempDir(t))
	u.SetAcceptGeneric()
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	for _, target := range []string{"https://missav.ws/", "https://jable.tv/", "https://missav.ws/dldss-588", "https://jable.tv/videos/mkmp-777/"} {
		start := time.Now()
		pageHTML, err := u.fetchPage(ctx, target)
		t.Logf("%s edge elapsed=%s err=%v len=%d accepted=%v acceptGeneric=%v", target, time.Since(start), err, len(pageHTML), edgePageAccepted(target, target, pageHTML), AcceptGeneric(target, target, pageHTML))
		if pageHTML != "" {
			t.Logf("%s head=%q challenge=%v", target, pageHTML[:min(len(pageHTML), 240)], strings.Contains(pageHTML, "Just a moment") || strings.Contains(pageHTML, "chl_page") || strings.Contains(pageHTML, "cf-mitigated"))
		}
	}
	for _, source := range []string{sourceMissav, sourceJable} {
		start := time.Now()
		page, err := engine.nativeCatalog(ctx, nativeInput{Source: source, Page: 1, Force: true})
		t.Logf("catalog %s elapsed=%s err=%v items=%d", source, time.Since(start), err, len(page.Items))
		if len(page.Items) > 0 {
			t.Logf("catalog %s first=%+v", source, page.Items[0])
		}
	}
}
