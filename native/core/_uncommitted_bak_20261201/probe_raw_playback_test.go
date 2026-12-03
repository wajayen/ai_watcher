package core

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestProbeRawPlaybackHeader(t *testing.T) {
	now := time.Now()
	videoID := "7664961183094410265"
	payload := map[string]any{
		"video_id": videoID, "content_type": 1,
		"biz_param": map[string]any{"need_all_video_definition": true, "video_platform": 3},
	}
	body, _ := json.Marshal(payload)
	res := registerHongguoDeviceOnce()
	fmt.Printf("註冊: did=%s iid=%s err=%v cookieLen=%d\n", res.DeviceID, res.InstallID, res.Err, len(res.Cookie))
	if res.Err != nil { t.Fatal(res.Err) }
	query := url.Values{
		"aid": {"8662"}, "app_name": {"novelread"},
		"version_code": {"71332"}, "version_name": {"7.1.3.32"},
		"manifest_version_code": {"71332"}, "update_version_code": {"71332"},
		"channel": {"update_64"}, "device_platform": {"android"}, "os": {"android"},
		"ssmix": {"a"}, "device_type": {"25053RT47C"}, "device_brand": {"Redmi"},
		"language": {"zh"}, "os_api": {"36"}, "os_version": {"16"}, "resolution": {"1280*2772"},
		"dpi": {"520"}, "ac": {"wifi"}, "device_id": {res.DeviceID}, "iid": {res.InstallID},
		"_rticket": {strconv.FormatInt(now.UnixMilli(), 10)},
	}
	u := hongguoAppBaseURL + "/novel/player/video_model/v1/?" + query.Encode()
	req, err := http.NewRequest(http.MethodPost, u, bytes.NewReader(body))
	if err != nil { t.Fatal(err) }
	req.Header.Set("User-Agent", "com.phoenix.read/71332 (Linux; U; Android 16; zh_CN)")
	req.Header.Set("Content-Type", "application/json; charset=utf-8")
	req.Header.Set("Accept", "application/json")
	if res.Cookie != "" { req.Header.Set("Cookie", res.Cookie) }
	signHongguoRequest(req, body, now)
	fmt.Println("== 請求 URL =="); fmt.Println(u)
	fmt.Println("== 簽名後 header ==")
	for k, v := range req.Header { fmt.Printf("  %s: %s\n", k, strings.Join(v, "")) }
	client := &http.Client{Timeout: 25 * time.Second}
	resp, err := client.Do(req)
	if err != nil { t.Fatalf("HTTP err: %v", err) }
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	fmt.Printf("== 回應: HTTP %d, len=%d ==\n", resp.StatusCode, len(raw))
	for k, v := range resp.Header { fmt.Printf("  %s: %s\n", k, strings.Join(v, " ")) }
	n := int(math.Min(float64(len(raw)), 800))
	if len(raw) > 0 {
		fmt.Printf("== Body 前 %d 字元 ==\n", n)
		fmt.Println(string(raw[:n]))
	}
}
