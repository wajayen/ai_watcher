package core

import (
	"bytes"
	"context"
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

// 樣本成功參數（/byte/ugc/multi_video_model/ + form body + 無簽章）。
// 唯一差異：device_id/iid/cookie 改用我們自己 device_register 註冊態身份。
const sampleUA = "com.phoenix.read/71532 (Linux; U; Android 9; SM-N9860; Build/PQ3A.190705.10241111;tt-ok/3.12.13.20)"

func sampleFormQuery(did, iid string) url.Values {
	return url.Values{
		"aid": {"8662"}, "app_name": {"novelread"}, "version_code": {"71532"},
		"version_name": {"7.1.5.32"}, "manifest_version_code": {"71532"}, "update_version_code": {"7153201"},
		"device_platform": {"android"}, "os": {"android"}, "ssmix": {"a"},
		"device_type": {"SM-N9860"}, "device_brand": {"samsung"}, "language": {"zh"},
		"os_api": {"28"}, "os_version": {"9"}, "resolution": {"1080x2340"}, "dpi": {"420"},
		"ac": {"wifi"}, "channel": {"novelreader"}, "ab_version": {"71532_1.0.0_0"},
		"device_id": {did}, "iid": {iid},
		"_rticket": {strconv.FormatInt(time.Now().UnixMilli(), 10)},
	}
}

// hitNoSign 無簽章（prepare=nil）= 樣本成功做法。帶 cookie。
func hitNoSign(d *Downloader, did, iid, cookie string, ctx context.Context, method, path string, query url.Values, body []byte, ctype string) (int, int, string, map[string]any, error) {
	req, err := http.NewRequestWithContext(ctx, method, hongguoAppBaseURL+path, bytes.NewReader(body))
	if err != nil {
		return 0, 0, "", nil, err
	}
	req.Header.Set("User-Agent", sampleUA)
	req.Header.Set("Accept", "application/json")
	if cookie != "" {
		req.Header.Set("Cookie", cookie)
	}
	if ctype != "" {
		req.Header.Set("Content-Type", ctype)
	}
	req.URL.RawQuery = query.Encode()
	resp, derr := d.doPreparedCatalogRequest(req, 25*time.Second, nil) // 無簽章
	if derr != nil {
		return 0, 0, "", nil, derr
	}
	content, _ := io.ReadAll(io.LimitReader(resp.Body, providerMaxBodyBytes+1))
	resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return resp.StatusCode, len(content), "", nil, fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	if len(content) == 0 {
		return resp.StatusCode, 0, "", nil, fmt.Errorf("empty body")
	}
	var result map[string]any
	if jerr := json.Unmarshal(content, &result); jerr != nil {
		return resp.StatusCode, len(content), "", nil, fmt.Errorf("bad json: %v", jerr)
	}
	code := mapString(result, "code", "Code", "status_code")
	return resp.StatusCode, len(content), code, result, nil
}

func TestProbeSampleNoSign(t *testing.T) {
	dir := t.TempDir()
	engine, err := newNativeEngine(dir)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 200*time.Second)
	defer cancel()

	// 註冊並取身份+cookie
	client := engine.downloader.hongguoClient()
	client.ensureHongguoRegistered()
	client.mu.Lock()
	did, iid := client.state.DeviceID, client.state.InstallID
	client.mu.Unlock()
	cookie := client.hongguoCookieHeader()
	fmt.Printf("== 註冊身份 did=%s iid=%s cookie=%q\n", did, iid, cookie)
	if cookie == "" {
		t.Fatal("no cookie from register")
	}

	sid := "7710503618658454553"
	vid := "7664960983332310041"

	// A. 樣本播放接口：/byte/ugc/multi_video_model/ + form body + 註冊態身份+cookie + 無簽章
	fmt.Println("\n== A. /byte/ugc/multi_video_model/ 註冊態+無簽章 ==")
	form := "cmd=multi_video_model&item_ids=%5B%22" + vid + "%22%5D&data_type=1&from=novelweb"
	st, bl, code, res, err := hitNoSign(engine.downloader, did, iid, cookie, ctx, http.MethodPost, "/byte/ugc/multi_video_model/", sampleFormQuery(did, iid), []byte(form), "application/x-www-form-urlencoded")
	fmt.Printf("  A. status=%d bodyLen=%d code=%q err=%v\n", st, bl, code, err)
	if res != nil {
		raw, _ := json.Marshal(res)
		s := string(raw)
		if len(s) > 2000 {
			s = s[:2000]
		}
		fmt.Printf("  A. RAW: %s\n", s)
	}

	// B. video_detail 集數列表：JSON body series_id + 無簽章 + cookie
	fmt.Println("\n== B. /novel/player/video_detail/v1/ 無簽章+cookie ==")
	jb, _ := json.Marshal(map[string]any{"series_id": sid})
	st, bl, code, res, err = hitNoSign(engine.downloader, did, iid, cookie, ctx, http.MethodPost, "/novel/player/video_detail/v1/", sampleFormQuery(did, iid), jb, "application/json; charset=utf-8")
	fmt.Printf("  B. status=%d bodyLen=%d code=%q err=%v\n", st, bl, code, err)
	if res != nil {
		raw, _ := json.Marshal(res)
		s := string(raw)
		fmt.Printf("  B. keys=%v first500=%s\n", mapKeys(res), truncate(s, 500))
	}
}

func mapKeys(m map[string]any) []string {
	ks := []string{}
	for k := range m {
		ks = append(ks, k)
	}
	_ = strings.Join
	return ks
}