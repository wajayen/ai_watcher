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

func TestProbeMultiVideoDetail(t *testing.T) {
	dir, err := os.MkdirTemp("", "hgprobe")
	if err != nil { t.Fatal(err) }
	defer os.RemoveAll(dir)
	engine, err := newNativeEngine(dir)
	if err != nil { t.Fatalf("engine: %v", err) }
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()

	sid := "7710503618658454553"
	bodyMaps := []map[string]any{
		{"series_id": sid},
		{"group_id": sid},
		{"item_id": sid},
		{"series_id": sid, "detail_page_version": 0},
	}
	for _, body := range bodyMaps {
		fmt.Printf("== multi_video_detail/preload/v1 body=%v ==\n", body)
		result, err := engine.downloader.hongguoAppRequest(ctx, http.MethodPost, "/novel/player/multi_video_detail/preload/v1", nil, body)
		if err != nil {
			fmt.Printf("  ERR: %v\n", err)
			continue
		}
		raw, _ := json.Marshal(result)
		s := string(raw)
		if len(s) > 60000 { s = s[:60000] }
		fmt.Printf("  RAW: %s\n", s)
		video := nestedMap(result, "data", "video_data")
		list := anyList(video["video_list"])
		fmt.Printf("  video_list len: %d\n", len(list))
		for i, row := range list {
			if i >= 6 { break }
			v, _ := row.(map[string]any)
			fmt.Printf("  [%d] vid=%q series=%q idx=%q\n", i, mapString(v,"vid"), mapString(v,"series_id"), mapString(v,"vid_index"))
		}
	}
}
