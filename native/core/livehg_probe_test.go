//go:build livehgprobe

package core

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

// TestLiveHgWebRoute 對齊 sunnysky123/hongguo-web 的單集片源接口與 djapi 備援。
func TestLiveHgWebRoute(t *testing.T) {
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
	t.Logf("device device_id=%s install_id=%s", reg.DeviceID, reg.InstallID)
	cdid := newHongguoDeviceID()
	now := time.Now()
	values := url.Values{}
	for key, val := range map[string]string{
		"ac": "wifi", "channel": "update_64", "aid": "8662", "app_name": "novelread",
		"version_code": "73932", "version_name": "7.3.9.32", "device_platform": "android",
		"os": "android", "ssmix": "a", "device_type": "25053RT47C", "device_brand": "Redmi",
		"language": "zh", "os_api": "36", "os_version": "16", "manifest_version_code": "73932",
		"resolution": "1280*2772", "dpi": "520", "update_version_code": "73932",
		"host_abi": "arm64-v8a", "dragon_device_type": "phone", "pv_player": "73932",
		"compliance_status": "0", "need_personal_recommend": "1", "player_so_load": "1",
		"is_android_pad_screen": "0", "iid": reg.InstallID, "cdid": cdid,
		"device_id": reg.DeviceID, "ts": strconv.FormatInt(now.Unix(), 10),
	} {
		values[key] = []string{val}
	}
	payload := map[string]any{
		"video_id":                  videoID,
		"video_id_type":             0,
		"device_level":              4,
		"need_all_video_definition": true,
		"need_mp4_align":            false,
		"use_os_player":             false,
		"video_platform":            1024,
		"source":                    4,
		"from_video_id":             "",
	}
	rawBody, err := json.Marshal(payload)
	if err != nil {
		t.Fatal(err)
	}
	var gzBody bytes.Buffer
	gzw, gzErr := gzip.NewWriterLevel(&gzBody, gzip.BestCompression)
	if gzErr != nil {
		t.Fatal(gzErr)
	}
	if _, gzErr = gzw.Write(rawBody); gzErr != nil {
		t.Fatal(gzErr)
	}
	if gzErr = gzw.Close(); gzErr != nil {
		t.Fatal(gzErr)
	}
	body := gzBody.Bytes()
	if err != nil {
		t.Fatal(err)
	}
	signed, err := signHongguoPlaybackV5("https://reading.snssdk.com/novel/player/video_model/v1/", values, body, now, hongguoV5Field21)
	if err != nil {
		t.Fatalf("sign: %v", err)
	}
	cli := &http.Client{Timeout: 20 * time.Second, Transport: &http.Transport{ForceAttemptHTTP2: false}}
	defer cli.CloseIdleConnections()
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, signed.URL, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("User-Agent", "okhttp/4.12.0")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("Content-Encoding", "gzip")
	req.Header.Set("Content-Type", "application/json; charset=UTF-8")
	req.Header.Set("x-xs-from-web", "0")
	req.Header.Set("x-ss-req-ticket", strconv.FormatInt(now.UnixMilli(), 10))
	req.Header.Set("x-tt-request-tag", "t=0;n=0")
	req.Header.Set("sdk-version", "2")
	req.Header.Set("passport-sdk-version", "50561")
	req.Header.Set("x-vc-bdturing-sdk-version", "3.7.2.cn")
	req.Header.Set("x-tt-dt", "")
	for key, value := range signed.Headers {
		req.Header.Set(key, value)
	}
	resp, err := cli.Do(req)
	if err != nil {
		t.Fatalf("video_model/v1: %v", err)
	}
	defer resp.Body.Close()
	content, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	t.Logf("video_model/v1 HTTP %d bytes=%d head=%s", resp.StatusCode, len(content), truncate(string(content), 600))

	// video_tab 備援（73932 版本族、device_level=1、無正文）
	tabValues := url.Values{}
	for key, list := range values {
		tabValues[key] = list
	}
	tabValues.Set("device_level", "1")
	tabValues.Set("ts", strconv.FormatInt(time.Now().Unix(), 10))
	tabSigned, tabErr := signHongguoPlaybackV5("https://api5-normal-sinfonlineb.fqnovel.com/reading/bookapi/video_tab/multi_video_model/v1/", tabValues, nil, time.Now(), hongguoV5Field21)
	if tabErr == nil {
		tabReq, err := http.NewRequestWithContext(ctx, http.MethodGet, tabSigned.URL, nil)
		if err == nil {
			tabReq.Header.Set("User-Agent", req.Header.Get("User-Agent"))
			tabReq.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
			for key, value := range tabSigned.Headers {
				tabReq.Header.Set(key, value)
			}
			if tabResp, tabDoErr := cli.Do(tabReq); tabDoErr == nil {
				tabBody, _ := io.ReadAll(io.LimitReader(tabResp.Body, 1<<20))
				tabResp.Body.Close()
				t.Logf("video_tab HTTP %d bytes=%d head=%s", tabResp.StatusCode, len(tabBody), truncate(string(tabBody), 600))
			} else {
				t.Logf("video_tab err=%v", tabDoErr)
			}
		}
	} else {
		t.Logf("video_tab sign err=%v", tabErr)
	}

	// djapi 備援：HTTP/1.1 強制 + 明文 HTTP 雙試
	ref, _ := json.Marshal(hongguoPlaybackReference{ContentType: 1004, SeriesID: seriesID, VideoID: videoID, VideoPlatform: 3})
	djQuery := url.Values{"id": {base64StdEncode(ref)}}
	for _, endpoint := range []string{
		hongguoPlaybackAPI + "?" + djQuery.Encode(),
		strings.Replace(hongguoPlaybackAPI, "https://", "http://", 1) + "?" + djQuery.Encode(),
	} {
		djReq, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if err != nil {
			continue
		}
		djReq.Header.Set("User-Agent", "com.phoenix.read/74332")
		djReq.Header.Set("Referer", hongguoBaseURL+"/")
		if djResp, djErr := cli.Do(djReq); djErr == nil {
			djBody, _ := io.ReadAll(io.LimitReader(djResp.Body, 1<<20))
			djResp.Body.Close()
			t.Logf("djapi %s HTTP %d bytes=%d head=%s", endpoint[:30], djResp.StatusCode, len(djBody), truncate(string(djBody), 400))
		} else {
			t.Logf("djapi %s err=%v", endpoint[:30], djErr)
		}
	}

	// api5 player/v1（sunnysky123 備援路徑）
	playerValues := url.Values{}
	for key, list := range values {
		playerValues[key] = list
	}
	playerValues.Set("dr_scene", "player")
	playerValues.Set("device_level", "1")
	playerValues.Set("ts", strconv.FormatInt(time.Now().Unix(), 10))
	playerBody, playerErr := json.Marshal(map[string]any{"video_id": videoID, "content_type": 1004})
	if playerErr == nil {
		var pgz bytes.Buffer
		pgw, pErr := gzip.NewWriterLevel(&pgz, gzip.BestCompression)
		if pErr == nil {
			pgw.Write(playerBody)
			pgw.Close()
			playerSigned, signErr := signHongguoPlaybackV5("https://api5-normal-sinfonlinea.fqnovel.com/novel/player/multi_video_model/player/v1", playerValues, pgz.Bytes(), time.Now(), hongguoV5Field21)
			if signErr == nil {
				playerReq, pReqErr := http.NewRequestWithContext(ctx, http.MethodPost, playerSigned.URL, bytes.NewReader(pgz.Bytes()))
				if pReqErr == nil {
					playerReq.Header.Set("Content-Type", "application/json; charset=utf-8")
					playerReq.Header.Set("Content-Encoding", "gzip")
					playerReq.Header.Set("Accept", "application/json")
					playerReq.Header.Set("User-Agent", "okhttp/4.12.0")
					for key, value := range playerSigned.Headers {
						playerReq.Header.Set(key, value)
					}
					if playerResp, pDoErr := cli.Do(playerReq); pDoErr == nil {
						playerOut, _ := io.ReadAll(io.LimitReader(playerResp.Body, 1<<20))
						playerResp.Body.Close()
						t.Logf("player/v1 HTTP %d bytes=%d head=%s", playerResp.StatusCode, len(playerOut), truncate(string(playerOut), 600))
					} else {
						t.Logf("player/v1 err=%v", pDoErr)
					}
				}
			} else {
				t.Logf("player/v1 sign err=%v", signErr)
			}
		}
	}

	// 網頁直鏈各畫質檔名探測
	for _, def := range []string{"1080p", "720p", "480p", "360p"} {
		u := fmt.Sprintf("https://hongguoduanju.com/video/public/%s/%s.mp4", videoID, def)
		hr, hErr := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
		if hErr != nil {
			continue
		}
		hr.Header.Set("User-Agent", req.Header.Get("User-Agent"))
		hr.Header.Set("Referer", hongguoBaseURL+"/")
		if resp, doErr := cli.Do(hr); doErr == nil {
			resp.Body.Close()
			t.Logf("web %s HTTP %d", def, resp.StatusCode)
		} else {
			t.Logf("web %s err=%v", def, doErr)
		}
	}

	// 既有全鏈：看哪條回內容
	if media, err := d.resolveHongguoV5Playback(ctx, seriesID, videoID); err == nil {
		t.Logf("V5 chain OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("V5 chain FAIL: %v", err)
	}
	if media, err := d.resolveHongguoPlaybackAPI(ctx, seriesID, videoID); err == nil {
		t.Logf("djapi chain OK url=%s quality=%d", media.URL, media.Quality)
	} else {
		t.Logf("djapi chain FAIL: %v", err)
	}
}

func base64StdEncode(raw []byte) string {
	return base64.StdEncoding.EncodeToString(raw)
}

// TestLiveHgNoSignRoute 驗證 miaoxiaohu/hongguoTV 無簽名取址路由（註冊身份 + 不帶簽名頭）。
func TestLiveHgNoSignRoute(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	d := engine.downloader
	const seriesID = "7648960473907350552"
	const videoID = "7648966699399531544"
	media, err := d.resolveHongguoV5Playback(ctx, seriesID, videoID)
	if err != nil {
		t.Fatalf("resolveHongguoV5Playback: %v", err)
	}
	t.Logf("media url=%s quality=%d mime=%s", media.URL, media.Quality, media.MimeType)
}

// TestLiveHgNoSignRaw 直接重放 miaoxiaohu 無簽名取址請求，印出原始回應定位空 body 根因。
func TestLiveHgNoSignRaw(t *testing.T) {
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
		t.Fatalf("register: %v", err)
	}
	t.Logf("device device_id=%s install_id=%s", reg.DeviceID, reg.InstallID)
	cdid := newHongguoDeviceID()
	rt := strconv.FormatInt(time.Now().UnixMilli(), 10)
	ordered := []struct{ k, v string }{
		{"aid", "8662"}, {"app_name", "novelread"}, {"version_code", "71332"},
		{"update_version_code", "71332"}, {"manifest_version_code", "71332"},
		{"os", "android"}, {"ssmix", "a"}, {"channel", "update_64"},
		{"device_platform", "android"}, {"device_type", "25053RT47C"},
		{"device_brand", "Redmi"}, {"os_version", "16"}, {"os_api", "36"},
		{"ac", "wifi"}, {"language", "zh"}, {"host_abi", "arm64-v8a"},
		{"resolution", "1280*2772"}, {"dpi", "520"}, {"dragon_device_type", "phone"},
		{"pv_player", "71332"}, {"compliance_status", "0"}, {"need_personal_recommend", "1"},
		{"player_so_load", "1"}, {"is_android_pad_screen", "0"}, {"ts", rt},
		{"device_id", reg.DeviceID}, {"iid", reg.InstallID}, {"cdid", cdid}, {"_rticket", rt},
	}
	q := url.Values{}
	for _, kv := range ordered {
		q.Set(kv.k, kv.v)
	}
	payload := hongguoNoSignModelPayload(videoID)
	body, _ := json.Marshal(payload)
	hosts := []string{
		"https://api5-normal-sinfonlineb.fqnovel.com",
		"https://api5-normal-sinfonlinea.fqnovel.com",
		"https://api5-normal-sinfonlinec.fqnovel.com",
		"https://reading.snssdk.com",
	}
	for _, h := range hosts {
		u := h + "/novel/player/multi_video_model/v1/?" + q.Encode()
		req, _ := http.NewRequestWithContext(ctx, http.MethodPost, u, bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json; charset=UTF-8")
		req.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
		req.Header.Set("User-Agent", "com.phoenix.read/71532 (Linux; U; Android 9; SM-N9860; Build/PQ3A.190705.10241111;tt-ok/3.12.13.20)")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Logf("%s err=%v", h, err)
			continue
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		t.Logf("%s status=%d len=%d head=%q", h, resp.StatusCode, len(raw), firstN(raw, 220))
	}
}
func firstN(b []byte, n int) string {
	if len(b) > n {
		return string(b[:n])
	}
	return string(b)
}

// TestLiveHgWebQualities 探測網頁公開頁各清晰度位址是否實際存在。
func TestLiveHgWebQualities(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Minute)
	defer cancel()
	const videoID = "7648966699399531544"
	for _, q := range []string{"360p", "540p", "720p", "1080p", "4k"} {
		u := fmt.Sprintf("https://hongguoduanju.com/video/public/%s/%s.mp4", videoID, q)
		req, _ := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
		req.Header.Set("Range", "bytes=0-65535")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Logf("%s err=%v", q, err)
			continue
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		t.Logf("%s status=%d len=%d head=%q", q, resp.StatusCode, len(raw), firstN(raw, 32))
	}
}

// TestLiveHgFallbackProbes 探測 djapi 明文、openhongguo 匿名與 reading.snssdk 簽名取址。
func TestLiveHgFallbackProbes(t *testing.T) {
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
		t.Fatalf("register: %v", err)
	}
	cdid := newHongguoDeviceID()
	q := url.Values{}
	for key, val := range map[string]string{
		"aid": "8662", "app_name": "novelread", "version_code": "74332",
		"os": "android", "ssmix": "a", "channel": "vivo_8662_64",
		"device_platform": "android", "device_type": "PGT-AN10",
		"os_version": "12", "os_api": "36", "ac": "wifi", "language": "zh",
		"host_abi": "arm64-v8a", "device_id": reg.DeviceID, "iid": reg.InstallID,
		"cdid": cdid, "_rticket": strconv.FormatInt(time.Now().UnixMilli(), 10),
	} {
		q[key] = []string{val}
	}
	payload := hongguoPlayerV1Payload(videoID)
	body, _ := json.Marshal(payload)
	probes := []struct{ name, url string }{
		{"djapi-plain", "http://djapi.999888456.xyz/api/hongguo/play?series_id=" + seriesID + "&video_id=" + videoID},
		{"openhg", "https://openhongguo.com/api/play?video_id=" + videoID},
		{"snssdk-signed", "https://reading.snssdk.com/novel/player/multi_video_model/v1/?" + q.Encode()},
	}
	for _, pr := range probes {
		req, _ := http.NewRequestWithContext(ctx, http.MethodPost, pr.url, bytes.NewReader(body))
		req.Header.Set("Content-Type", "application/json; charset=UTF-8")
		req.Header.Set("Accept", "application/json")
		req.Header.Set("User-Agent", "com.phoenix.read/73932 (Linux; U; Android 12; zh_CN_#Hans; PGT-AN10; Build/V417IR;tt-ok/3.12.13.20)")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Logf("%s err=%v", pr.name, err)
			continue
		}
		raw, _ := io.ReadAll(resp.Body)
		resp.Body.Close()
		t.Logf("%s status=%d len=%d head=%q", pr.name, resp.StatusCode, len(raw), firstN(raw, 200))
	}
}
