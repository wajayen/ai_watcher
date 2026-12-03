package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"testing"
	"time"
)

func TestProbeHongguoRose(t *testing.T) {
	dir, err := os.MkdirTemp("", "hgprobe")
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

	fmt.Println("== App video_detail/v1 (series_id) FULL ==")
	result, err := engine.downloader.hongguoAppRequest(ctx, http.MethodPost, "/novel/player/video_detail/v1/", nil, map[string]any{"series_id": seriesID})
	if err != nil {
		fmt.Printf("  ERR: %v\n", err)
	} else {
		raw, _ := json.Marshal(result)
		s := string(raw)
		if len(s) > 40000 {
			s = s[:40000]
		}
		fmt.Printf("  RAW: %s\n", s)
		video := nestedMap(result, "data", "video_data")
		list := anyList(video["video_list"])
		fmt.Printf("  video_list len: %d\n", len(list))
		for i, row := range list {
			if i >= 5 {
				break
			}
			v, _ := row.(map[string]any)
			fmt.Printf("  [%d] vid=%q series=%q idx=%q\n", i, mapString(v, "vid"), mapString(v, "series_id"), mapString(v, "vid_index"))
		}
	}
}