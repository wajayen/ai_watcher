package core

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"testing"
	"time"
)

func TestLiveHgDomainProbe(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	d := engine.downloader
	if _, err := d.registerHongguoDevice(ctx); err != nil {
		t.Fatalf("device register: %v", err)
	}
	client := d.hongguoClient()
	client.mu.Lock()
	deviceID, installID := client.state.DeviceID, client.state.InstallID
	client.mu.Unlock()
	keyword := "\u4e00\u7eb8\u4f11\u4e66\u540e\uff0c\u6211\u624b\u63e1\u7a7a\u95f4\u5e26\u5a18\u5bb6\u81f4\u5bcc"
	paths := []string{"/reading/bookapi/search/tab/v", "/reading/bookapi/search/suggest/v"}
	for _, path := range paths {
		for _, base := range hongguoAppSearchBases {
			extra := url.Values{}
			if path == "/reading/bookapi/search/tab/v" {
				extra.Set("query", keyword)
				extra.Set("tab_name", "feed")
				extra.Set("search_source", "1")
				extra.Set("offset", "0")
				extra.Set("count", "10")
				extra.Set("use_correct", "true")
			} else {
				extra.Set("query", keyword)
			}
			query := url.Values{
				"aid": {"8662"}, "app_name": {"novelread"}, "version_code": {"73532"}, "version_name": {"7.3.5.32"},
				"manifest_version_code": {"73532"}, "update_version_code": {"73532"}, "channel": {"update_64"},
				"device_platform": {"android"}, "os": {"android"}, "ssmix": {"a"}, "device_type": {"25053RT47C"},
				"device_brand": {"Redmi"}, "language": {"zh"}, "os_api": {"36"}, "os_version": {"16"},
				"resolution": {"1280*2772"}, "dpi": {"520"}, "ac": {"wifi"}, "device_id": {deviceID}, "iid": {installID},
			}
			for key, values := range extra {
				query[key] = append([]string(nil), values...)
			}
			now := time.Now()
			query.Set("_rticket", strconv.FormatInt(now.UnixMilli(), 10))
			req, err := http.NewRequestWithContext(ctx, http.MethodGet, strings.TrimRight(base, "/")+path+"?"+query.Encode(), nil)
			if err != nil {
				t.Fatalf("%s: %v", base, err)
			}
			req.Header.Set("User-Agent", hongguoAppUserAgent)
			req.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
			req.Header.Set("Cookie", hongguoGuestCookie(deviceID, installID))
			req.Header.Set("X-TT-Trace-Host", hongguoTraceHost())
			req.Header.Set("X-XS-From-Web", "0")
			req.Header.Set("Sdk-Version", "2")
			req.Header.Set("passport-sdk-version", "50561")
			req.Header.Set("x-ss-dp", "8662")
			req.Header.Set("x-tt-store-region", "cn")
			req.Header.Set("x-tt-store-region-src", "did")
			signHongguoRequest(req, nil, now)
			if argusHeaders, argusErr := hongguoArgusPlaybackHeaders(req.URL.RawQuery, nil, now.Unix()); argusErr == nil {
				for key, value := range argusHeaders {
					req.Header.Set(key, value)
				}
			}
			resp, err := d.doPreparedCatalogRequest(req, 20*time.Second, func(prepared *http.Request) {
				prepared.URL.RawQuery = query.Encode()
				signHongguoRequest(prepared, nil, time.Now())
				if h, e := hongguoArgusPlaybackHeaders(prepared.URL.RawQuery, nil, time.Now().Unix()); e == nil {
					for key, value := range h {
						prepared.Header.Set(key, value)
					}
				}
			})
			if err != nil {
				t.Logf("%s %s -> ERR %v", base, path, err)
				continue
			}
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 4096))
			resp.Body.Close()
			snippet := strings.TrimSpace(string(body))
			if len(snippet) > 300 {
				snippet = snippet[:300]
			}
			t.Logf("%s %s -> HTTP %d len=%d body=%q", base, path, resp.StatusCode, len(body), snippet)
		}
	}
	_ = bytes.MinRead
}
