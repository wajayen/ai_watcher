//go:build livehgprobe

package core

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"testing"
	"time"
)

// TestLiveHgArgusVideoTab 直接走 kuoluoss/zhenguojian 的 video_tab GET + 真實 551 Argus/Ladon 簽章，
// 驗證是否從 HTTP 200 空 body 變為有數據。
func TestLiveHgArgusVideoTab(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	d := engine.downloader
	const seriesID = "7648960473907350552"
	const videoID = "7648966699399531544"

	reg, err := d.registerHongguoDevice(ctx)
	if err != nil {
		t.Fatalf("device register: %v", err)
	}
	deviceID, installID := reg.DeviceID, reg.InstallID
	cdid := newHongguoDeviceID()
	now := time.Now()
	values := url.Values{}
	for key, val := range map[string]string{
		"aid": "8662", "app_name": hongguoV5AppName, "os": "android", "ssmix": "a",
		"channel": hongguoV5Channel, "device_platform": "android", "device_type": hongguoV5DeviceType,
		"device_brand": "Redmi", "os_version": hongguoV5OsVersion, "os_api": "36", "ac": "wifi",
		"language": "zh", "host_abi": "arm64-v8a", "device_id": deviceID, "iid": installID, "cdid": cdid,
		"version_code": "73932", "update_version_code": "73932", "manifest_version_code": "73932",
		"version_name": "7.3.9.32", "resolution": "1280*2772", "dpi": "520", "pv_player": "73932",
		"compliance_status": "0", "need_personal_recommend": "1", "player_so_load": "1",
		"is_android_pad_screen": "0", "dragon_device_type": "phone",
	} {
		values[key] = []string{val}
	}
	parts := make([]string, 0, len(values)+8)
	for _, key := range []string{"aid", "app_name", "version_code", "version_name", "manifest_version_code", "update_version_code", "channel", "device_platform", "os", "ssmix", "device_type", "device_brand", "language", "os_api", "os_version", "resolution", "dpi", "ac", "host_abi", "dragon_device_type", "pv_player", "compliance_status", "need_personal_recommend", "player_so_load", "is_android_pad_screen"} {
		if raw := values.Get(key); raw != "" {
			parts = append(parts, hongguoV5Encode(key)+"="+hongguoV5Encode(raw))
		}
	}
	parts = append(parts, hongguoV5Encode("device_id")+"="+hongguoV5Encode(deviceID), hongguoV5Encode("iid")+"="+hongguoV5Encode(installID), hongguoV5Encode("cdid")+"="+hongguoV5Encode(cdid))
	for _, pair := range hongguoVideoTabPairs(videoID) {
		parts = append(parts, hongguoV5Encode(pair[0])+"="+hongguoV5Encode(pair[1]))
	}
	parts = append(parts, hongguoV5Encode("ts")+"="+strconv.FormatInt(now.Unix(), 10), hongguoV5Encode("_rticket")+"="+strconv.FormatInt(time.Now().UnixMilli(), 10))
	argusQuery := strings.Join(parts, "&")
	requestURL := "https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/video_tab/multi_video_model/v1/?" + argusQuery
	headers, hErr := hongguoArgusPlaybackHeaders(argusQuery, nil, now.Unix())
	if hErr != nil {
		t.Fatalf("argus headers: %v", hErr)
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, requestURL, nil)
	if err != nil {
		t.Fatal(err)
	}
	for key, value := range headers {
		request.Header.Set(key, value)
	}
	request.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
	request.Header.Set("sdk-version", "2")
	request.Header.Set("x-xs-from-web", "0")
	request.Header.Set("passport-sdk-version", "50561")
	request.Header.Set("x-ss-dp", "8662")
	request.Header.Set("x-tt-request-tag", "t=0;n=0")
	request.Header.Set("x-tt-dt", "")
	request.Header.Set("x-tt-store-region", "cn")
	request.Header.Set("x-tt-store-region-src", "did")
	request.Header.Set("User-Agent", strings.Replace(hongguoV5PlayerUA, "71532", "73932", 1))
	resp, err := d.doPreparedCatalogRequest(request, 20*time.Second, func(*http.Request) {})
	if err != nil {
		t.Fatalf("video_tab request: %v", err)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, providerMaxBodyBytes+1))
	if err != nil {
		t.Fatalf("read body: %v", err)
	}
	resp.Body.Close()
	t.Logf("argus video_tab HTTP %d bytes=%d head=%s", resp.StatusCode, len(body), truncate(string(body), 800))
	var result map[string]any
	if json.Unmarshal(body, &result) == nil {
		if model, ok := findHongguoVideoModel(result, videoID); ok {
			t.Logf("找到 video model: keys=%s", sortedModelKeys(model))
			decoded, decErr := decodeHongguoJSONModel(model)
			if decErr != nil {
				t.Logf("video_model 解碼失敗: %v", decErr)
			} else {
				t.Logf("解碼後 model keys=%s head=%s", strings.Join(sortedModelKeys(decoded), ","), truncate(mustJSON(decoded), 2500))
				media, selErr := selectHongguoAppMedia(decoded)
				if selErr != nil {
					t.Logf("selectHongguoAppMedia 失敗: %v", selErr)
				} else {
					t.Logf("select 成功 quality=%d url=%s", media.Quality, truncate(media.URL, 200))
				}
			}
		} else {
			t.Logf("video_tab JSON 無 %s model；頂層 keys=%s", videoID, sortedModelKeys(result))
		}
	}
	// 端到端：完整 resolveHongguoV5Playback，看哪條路由先成功。
	media, resolveErr := d.resolveHongguoV5Playback(ctx, seriesID, videoID)
	if resolveErr != nil {
		t.Logf("resolveHongguoV5Playback 失敗: %v", resolveErr)
		return
	}
	t.Logf("端到端成功: url=%s", truncate(media.URL, 200))
}

func sortedModelKeys(m map[string]any) []string {
	keys := make([]string, 0, len(m))
	for key := range m {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	return keys
}

func decodeHongguoJSONModel(model map[string]any) (map[string]any, error) {
	if nested, ok := model["video_model"].(map[string]any); ok {
		return nested, nil
	}
	encoded, ok := model["video_model"].(string)
	if !ok || strings.TrimSpace(encoded) == "" {
		return nil, fmt.Errorf("無 video_model 欄位")
	}
	var decoded map[string]any
	decoder := json.NewDecoder(strings.NewReader(encoded))
	decoder.UseNumber()
	if err := decoder.Decode(&decoded); err != nil {
		return nil, err
	}
	return decoded, nil
}

func mustJSON(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		return fmt.Sprintf("%v", v)
	}
	return string(b)
}
