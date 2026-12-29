//go:build liveadult || livejable || live_missav || livemissav

package core

import (
	"context"
	"testing"
	"time"
)

func TestLiveEdgeRenderPlayback(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Minute)
	defer cancel()
	cases := []struct {
		site   directVideoSite
		page   string
		origin string
	}{
		{missavSite, "https://missav.ws/dldss-588", "https://missav.ws/"},
		{jableSite, "https://jable.tv/videos/mkmp-777/", "https://jable.tv/"},
	}
	for _, c := range cases {
		pageBody, err := d.fetchProviderText(ctx, c.page, c.origin)
		if err != nil {
			t.Errorf("%s 靜態頁失敗：%v", c.site.id, err)
			continue
		}
		start := time.Now()
		media, err := d.adultEdgeRenderPlayback(ctx, c.site, c.page, pageBody)
		t.Logf("%s elapsed=%s err=%v media=%+v", c.site.id, time.Since(start), err, media)
		if err == nil && media.URL == "" {
			t.Errorf("%s 取得空播放位址", c.site.id)
		}
	}
}
