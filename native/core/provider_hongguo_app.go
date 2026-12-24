package core

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

type hongguoAppRouteOverride struct {
	base        string
	versionCode string
	versionName string
}

const hongguoAppBaseURL = "https://api5-normal-sinfonlineb.fqnovel.com"

const hongguoAppFallbackBaseURL = "https://api5-normal-sinfonlinea.fqnovel.com"

var hongguoAppSearchBases = []string{
	"https://api5-normal-sinfonlinea.fqnovel.com",
	"https://api5-normal-lf.fqnovel.com",
	"https://api5-normal-lq.fqnovel.com",
	"https://api5-normal-sinfonlineb.fqnovel.com",
	"https://api5-normal-hl.fqnovel.com",
}

const hongguoAppUserAgent = "com.phoenix.read/74532 (Linux; U; Android 16; zh_TW; 25053RT47C; Build/BP2A.250605.031.A3)"

type hongguoCatalogCursor struct {
	Offset        int       `json:"offset"`
	SDKCursor     string    `json:"sdkCursor,omitempty"`
	SessionID     string    `json:"sessionId,omitempty"`
	LastID        string    `json:"lastId,omitempty"`
	PageSignature string    `json:"pageSignature,omitempty"`
	Initialized   bool      `json:"initialized"`
	Exhausted     bool      `json:"exhausted"`
	UpdatedAt     time.Time `json:"updatedAt"`
}

type hongguoCatalogState struct {
	Version         int                             `json:"version"`
	DeviceID        string                          `json:"deviceId"`
	InstallID       string                          `json:"installId"`
	Feeds           map[string]hongguoCatalogCursor `json:"feeds"`
	V5CooldownUntil time.Time                       `json:"v5CooldownUntil,omitempty"`
}

type hongguoAppClient struct {
	mu             sync.Mutex
	catalogMu      sync.Mutex
	baseURL        string
	state          hongguoCatalogState
	details        map[string]hongguoDetailEntry
	pending        map[string]*hongguoDetailCall
	searches       map[string]hongguoSearchEntry
	searchPending  map[string]*hongguoSearchCall
	suggestions    map[string]hongguoSuggestionEntry
	suggestPending map[string]*hongguoSuggestionCall
}

func (downloader *Downloader) hongguoClient() *hongguoAppClient {
	downloader.hongguoOnce.Do(func() {
		downloader.hongguo = &hongguoAppClient{
			baseURL: hongguoAppBaseURL,
			state:   hongguoCatalogState{Version: 2, DeviceID: newHongguoDeviceID(), InstallID: newHongguoDeviceID(), Feeds: map[string]hongguoCatalogCursor{}},
			details: map[string]hongguoDetailEntry{}, pending: map[string]*hongguoDetailCall{},
			searches: map[string]hongguoSearchEntry{}, searchPending: map[string]*hongguoSearchCall{},
			suggestions: map[string]hongguoSuggestionEntry{}, suggestPending: map[string]*hongguoSuggestionCall{},
		}
	})
	return downloader.hongguo
}

func cloneHongguoCatalogState(state *hongguoCatalogState) *hongguoCatalogState {
	if state == nil {
		return nil
	}
	cloned := *state
	cloned.Feeds = make(map[string]hongguoCatalogCursor, len(state.Feeds))
	for name, cursor := range state.Feeds {
		cloned.Feeds[name] = cursor
	}
	return &cloned
}

func (downloader *Downloader) restoreHongguoCatalog(state *hongguoCatalogState) {
	if state == nil || state.Version != 2 || !hongguoNumericID.MatchString(state.DeviceID) || !hongguoNumericID.MatchString(state.InstallID) {
		return
	}
	cloned := cloneHongguoCatalogState(state)
	for name, cursor := range cloned.Feeds {
		known := false
		for _, genre := range hongguoAppGenres {
			known = known || name == genre.key || name == "category:"+genre.key
		}
		if !known || !cursor.Initialized || cursor.Offset < 0 || cursor.Offset > 1_000_000 || len(cursor.SDKCursor) > 32768 || len(cursor.SessionID) > 4096 || len(cursor.LastID) > 256 || len(cursor.PageSignature) > 64 {
			delete(cloned.Feeds, name)
		}
	}
	client := downloader.hongguoClient()
	client.catalogMu.Lock()
	defer client.catalogMu.Unlock()
	client.mu.Lock()
	defer client.mu.Unlock()
	if len(client.state.Feeds) == 0 {
		client.state = *cloned
	}
}

func (downloader *Downloader) hongguoCatalogSnapshot() *hongguoCatalogState {
	client := downloader.hongguoClient()
	client.mu.Lock()
	defer client.mu.Unlock()
	return cloneHongguoCatalogState(&client.state)
}

func hongguoCatalogInitialized(state *hongguoCatalogState) bool {
	if state != nil && state.Version == 2 {
		for _, cursor := range state.Feeds {
			if cursor.Initialized {
				return true
			}
		}
	}
	return false
}

func hongguoCatalogHasMore(state *hongguoCatalogState) bool {
	for _, genre := range hongguoAppGenres {
		if state == nil || !state.Feeds[genre.key].Exhausted {
			return true
		}
	}
	return false
}

func (downloader *Downloader) hongguoAppRequest(ctx context.Context, method, path string, extra url.Values, payload any, overrides ...hongguoAppRouteOverride) (map[string]any, error) {
	client := downloader.hongguoClient()
	client.mu.Lock()
	base, deviceID, installID := client.baseURL, client.state.DeviceID, client.state.InstallID
	client.mu.Unlock()
	versionCode, versionName := "73532", "7.3.5.32"
	for _, override := range overrides {
		if trimmed := strings.TrimSpace(override.base); trimmed != "" {
			base = trimmed
		}
		if code := strings.TrimSpace(override.versionCode); code != "" {
			versionCode = code
		}
		if name := strings.TrimSpace(override.versionName); name != "" {
			versionName = name
		}
	}
	query := url.Values{
		"aid": {"8662"}, "app_name": {"novelread"}, "version_code": {versionCode}, "version_name": {versionName},
		"manifest_version_code": {versionCode}, "update_version_code": {versionCode}, "channel": {"update_64"},
		"device_platform": {"android"}, "os": {"android"}, "ssmix": {"a"}, "device_type": {"25053RT47C"},
		"device_brand": {"Redmi"}, "language": {"zh"}, "os_api": {"36"}, "os_version": {"16"},
		"resolution": {"1280*2772"}, "dpi": {"520"}, "ac": {"wifi"}, "device_id": {deviceID}, "iid": {installID},
	}
	for key, values := range extra {
		query[key] = append([]string(nil), values...)
	}
	var body []byte
	var err error
	if payload != nil {
		body, err = json.Marshal(payload)
		if err != nil {
			return nil, err
		}
	}
	searchPath := strings.Contains(path, "/reading/bookapi/search/")
	attempts := downloader.cfg.Retries
	if attempts < 1 {
		attempts = 1
	}
	if attempts > 3 {
		attempts = 3
	}
	var lastErr error
	for attempt := 0; attempt < attempts; attempt++ {
		if attempt > 0 {
			select {
			case <-time.After(time.Duration(attempt) * time.Second):
			case <-ctx.Done():
				return nil, ctx.Err()
			}
		}
		request, err := http.NewRequestWithContext(ctx, method, strings.TrimRight(base, "/")+path, bytes.NewReader(body))
		if err != nil {
			return nil, err
		}
		request.Header.Set("User-Agent", hongguoAppUserAgent)
		request.Header.Set("Accept", "application/json")
		if loginCookie := downloader.hongguoLoginCookie(); loginCookie != "" {
			request.Header.Set("Cookie", loginCookie)
		} else {
			request.Header.Set("Cookie", hongguoGuestCookie(deviceID, installID))
		}
		request.Header.Set("X-TT-Trace-Host", hongguoTraceHost())
		request.Header.Set("X-XS-From-Web", "0")
		request.Header.Set("Sdk-Version", "2")
		comment, _ := ctx.Value(hongguoCommentKey{}).(bool)
		var commentNonce hongguoCommentNonce
		if comment {
			commentNonce, err = newHongguoCommentNonce()
			if err != nil {
				return nil, errors.New("无法准备红果文字请求")
			}
			request.Header.Set("Comment-Source", "601")
			request.Header.Set("Server-Channel", "1000")
		}
		if payload != nil {
			request.Header.Set("Content-Type", "application/json; charset=utf-8")
		}
		response, err := downloader.doPreparedCatalogRequest(request, 20*time.Second, func(prepared *http.Request) {
			now := time.Now()
			query.Set("_rticket", strconv.FormatInt(now.UnixMilli(), 10))
			prepared.URL.RawQuery = query.Encode()
			if comment {
				signHongguoCommentRequest(prepared, commentNonce, now)
			} else {
				signHongguoRequest(prepared, body, now)
				if searchPath {
					if argusHeaders, argusErr := hongguoArgusPlaybackHeaders(prepared.URL.RawQuery, body, now.Unix()); argusErr == nil {
						for key, value := range argusHeaders {
							prepared.Header.Set(key, value)
						}
					}
					prepared.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
					prepared.Header.Set("passport-sdk-version", "50561")
					prepared.Header.Set("x-ss-dp", "8662")
					prepared.Header.Set("x-tt-store-region", "cn")
					prepared.Header.Set("x-tt-store-region-src", "did")
				}
			}
		})
		if err != nil {
			lastErr = err
			var backoff *requestBackoff
			if errors.As(err, &backoff) || ctx.Err() != nil {
				return nil, err
			}
			continue
		}
		content, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
		response.Body.Close()
		if readErr != nil {
			lastErr = readErr
			continue
		}
		if response.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("红果 App 接口 HTTP %d", response.StatusCode)
			if response.StatusCode >= 400 && response.StatusCode < 500 {
				return nil, lastErr
			}
			continue
		}
		if len(content) == 0 || len(content) > providerMaxBodyBytes {
			lastErr = errors.New("红果 App 接口未返回有效数据")
			if attempt < attempts-1 {
				if searchPath {
					base = hongguoAppSearchBases[(attempt+1)%len(hongguoAppSearchBases)]
				} else if attempt == 0 {
					base = hongguoAppFallbackBaseURL
				}
				continue
			}
			return nil, lastErr
		}
		var result map[string]any
		decoder := json.NewDecoder(bytes.NewReader(content))
		decoder.UseNumber()
		if err := decoder.Decode(&result); err != nil || result == nil {
			return nil, errors.New("红果 App 接口返回格式异常")
		}
		code := firstNonEmpty(mapString(result, "code", "Code", "status_code"), mapString(nestedMap(result, "BaseResp"), "StatusCode"))
		if code != "" && code != "0" {
			return nil, fmt.Errorf("红果 App 接口暂不可用（%s）", truncate(code, 20))
		}
		return result, nil
	}
	return nil, lastErr
}

func hongguoGuestCookie(deviceID, installID string) string {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return ""
	}
	token := strings.ToUpper(hex.EncodeToString(buf))
	return fmt.Sprintf("passport_csrf_token=%s; passport_csrf_token_default=%s; install_id=%s; ttreq=1.%s.%s", token, token, installID, strconv.FormatInt(time.Now().UnixMilli(), 10), strings.ToUpper(hex.EncodeToString(buf[:4])))
}

func hongguoTraceHost() string {
	buf := make([]byte, 24)
	if _, err := rand.Read(buf); err != nil {
		return ""
	}
	return strings.ToUpper(hex.EncodeToString(buf))
}
