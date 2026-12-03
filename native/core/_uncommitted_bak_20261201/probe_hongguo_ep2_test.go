package core

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

// TestProbeHongguoEpisode2 端到端打第二集播放。第二集 vid=7664961183094410265（數字 id → App video_model/v1）
func TestProbeHongguoEpisode2(t *testing.T) {
	dir, err := os.MkdirTemp("", "hgep2")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	engine, err := newNativeEngine(dir)
	if err != nil {
		t.Fatalf("engine: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 180*time.Second)
	defer cancel()

	seriesID := "7664958856774044697"
	videoID := "7664961183094410265" // 第二集 vid（數字 id）

	task := Task{
		DramaID: "hongguo:" + seriesID,
		Chapter: Chapter{VideoURL: "hongguo-cenc://" + videoID},
	}

	fmt.Println("== resolveHongguoMedia (第二集) ==")
	start := time.Now()
	media, err := engine.downloader.resolveHongguoMedia(ctx, task)
	if err != nil {
		t.Fatalf("ERR: %v", err)
	}
	fmt.Printf("  解析耗時: %v\n", time.Since(start))
	fmt.Printf("  URL: %s\n", media.URL)
	fmt.Printf("  Referer: %s\n", media.Referer)
	fmt.Printf("  CENCKey: %v (長度 %d)\n", media.CENCKey != nil, len(media.CENCKey))
	fmt.Printf("  Duration: %v\n", media.Duration)
	fmt.Printf("  Variants: %d 個\n", len(media.Variants))

	// 有效驗證：range 拉前 64KB 看是否 206/200 且不是空 body
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, media.URL, nil)
	if err != nil {
		t.Fatal(err)
	}
	if media.Referer != "" {
		req.Header.Set("Referer", media.Referer)
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64)")
	req.Header.Set("Range", "bytes=0-65535")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("GET: %v", err)
	}
	defer resp.Body.Close()
	buf := make([]byte, 64)
	n, _ := resp.Body.Read(buf)
	fmt.Printf("  GET HTTP %d, content-type=%s, 首%q\n", resp.StatusCode, resp.Header.Get("Content-Type"), buf[:n])
	if resp.StatusCode != http.StatusPartialContent && resp.StatusCode != http.StatusOK {
		t.Fatalf("串流掛掉, HTTP %d", resp.StatusCode)
	}
	if n == 0 {
		t.Fatal("213 body 為空, 串流未回數據")
	}
	fmt.Println("  PASS: 第二集串流可拉")
}