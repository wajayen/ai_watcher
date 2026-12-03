package core

import (
	"context"
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

func TestProbeHongguoPublicMP4(t *testing.T) {
	dir, err := os.MkdirTemp("", "hgpub")
	if err != nil {
		t.Fatal(err)
	}
	defer os.RemoveAll(dir)
	engine, err := newNativeEngine(dir)
	if err != nil {
		t.Fatalf("engine: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 120*time.Second)
	defer cancel()

	seriesID := "7710503618658454553"
	videoID := "v1_OrVn8y1MeMEceiaS9W_vEwgRLqA"

	fmt.Println("== resolveHongguoPublicMP4 ==")
	media, err := engine.downloader.resolveHongguoPublicMP4(ctx, seriesID, videoID)
	if err != nil {
		t.Fatalf("ERR: %v", err)
	}
	fmt.Printf("  media URL: %s\n", media.URL)

	// 直接抓 mp4 前 32KB 驗證可拉流且是 mp4（ftyp box）
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, media.URL, nil)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Referer", media.Referer)
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64)")
	req.Header.Set("Range", "bytes=0-32767")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("GET: %v", err)
	}
	defer resp.Body.Close()
	fmt.Printf("  HTTP %d, content-type=%s\n", resp.StatusCode, resp.Header.Get("Content-Type"))
	buf := make([]byte, 16)
	n, _ := resp.Body.Read(buf)
	fmt.Printf("  first bytes (%d): %q\n", n, buf[:n])
	if resp.StatusCode != http.StatusPartialContent && resp.StatusCode != http.StatusOK {
		t.Fatalf("拉流失敗, HTTP %d", resp.StatusCode)
	}
	if n >= 4 && string(buf[:4]) != "ftyp" && string(buf[4:8]) != "ftyp" {
		t.Fatalf("不是 mp4 檔頭: %q", buf[:n])
	}
	fmt.Println("  PASS: mp4 可拉流")
}