package core

import (
	"context"
	"testing"

	"github.com/beilunyang/openhongguo/sdk"
)

// TestHongguoSDKDetailRuntimeSmoke 是 runtime 冒煙測試：
// 1) 走 openhgLazy() 真實路徑建立匿名 SDK client（dataDir=t.TempDir()，
//    profile 自動建造免登入）；
// 2) 用 SDK Search 找一部真實含 >3 集的短劇；
// 3) 呼叫橋接函式 hongguoSDKDetail（其內部走 GetSeriesBatch），
//    驗證一次抓回全部分集、無 panic、非舊版 3 集預覽。
func TestHongguoSDKDetailRuntimeSmoke(t *testing.T) {
	ctx := context.Background()
	boot := &Downloader{cfg: Config{dataDir: t.TempDir()}}

	client, err := boot.openhgLazy()
	if err != nil {
		t.Fatalf("openhgLazy: %v", err)
	}

	page, err := client.Search(ctx, "热播", sdk.SearchOptions{PageSize: 8})
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	var target string
	var want int
	for _, s := range page.Items {
		if s.EpisodeCount > 3 {
			target, want = s.ID, s.EpisodeCount
			break
		}
	}
	if target == "" {
		t.Fatal("Search 找不到含 >3 集的短劇（可能反爬或 API 變動）")
	}
	var title string
	if len(page.Items) > 0 {
		title = page.Items[0].Title
	}
	t.Logf("target series=%s wantEpisodes=%d title=%q", target, want, title)

	got, err := boot.hongguoSDKDetail(ctx, target)
	if err != nil {
		t.Fatalf("hongguoSDKDetail: %v", err)
	}
	if len(got.Chapters) <= 3 {
		t.Fatalf("仍只有 %d 章（舊版 3 集預覽行為）", len(got.Chapters))
	}
	if len(got.Chapters) != want {
		t.Fatalf("分集數不符: got %d want %d", len(got.Chapters), want)
	}
	t.Logf("hongguoSDKDetail OK: %d chapters 全分批集, 與 EpisodeCount=%d 相符", len(got.Chapters), want)
	for i, ch := range got.Chapters {
		if ch.ID == "" || ch.VideoURL == "" {
			t.Fatalf("chapter[%d] 缺 ID/VideoURL: %+v", i, ch)
		}
	}

	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatalf("newNativeEngine: %v", err)
	}
	videoID := got.Chapters[0].VideoURL
	if len(videoID) > len("hongguo-cenc://") {
		videoID = videoID[len("hongguo-cenc://"):]
	}
	media, err := engine.downloader.resolveHongguoOpenHGMedia(ctx, videoID)
	if err != nil {
		t.Fatalf("resolveHongguoOpenHGMedia(%s): %v", videoID, err)
	}
	if media.URL == "" {
		t.Fatalf("resolveHongguoOpenHGMedia(%s) returned empty URL", videoID)
	}
	t.Logf("resolveHongguoOpenHGMedia OK: quality=%d variants=%d", media.Quality, len(media.Variants))
}