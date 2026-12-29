package core

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	fhttp "github.com/bogdanfinn/fhttp"
	tlsclient "github.com/bogdanfinn/tls-client"
	"github.com/bogdanfinn/tls-client/profiles"
)

const huangguoBrowserProfile = "Chrome 150"

type browserHTTPClient interface {
	Do(*fhttp.Request) (*fhttp.Response, error)
	CloseIdleConnections()
}

type huangguoBrowserTransport struct {
	base      http.RoundTripper
	router    *proxyRouter
	host      string
	insecure  bool
	record    func(diagnosticEvent)
	mu        sync.Mutex
	clients   map[string]browserHTTPClient
	newClient func(string) (browserHTTPClient, error)
	edge      edgePageFetcher
	cfMu      sync.Mutex
	cfCache   map[string]cfUnlockEntry
	cfFlights    map[string]*cfUnlockFlight
	cfDomainMu   sync.Mutex
	cfDomainCache map[string]domainClearanceEntry
}

type domainClearanceEntry struct {
	cookies []string
	expires time.Time
}

type edgePageFetcher interface {
	fetchPage(ctx context.Context, targetURL string) (string, error)
	clearanceCookies(ctx context.Context, targetURL string) ([]string, error)
}

type cfUnlockEntry struct {
	html    string
	cookies []string
	expires time.Time
}

type cfUnlockFlight struct {
	done    chan struct{}
	html    string
	cookies []string
	err     error
}

func newHuangguoBrowserTransport(base http.RoundTripper, downloader *Downloader) *huangguoBrowserTransport {
	configured, _ := url.Parse(downloader.providerBaseURL(sourceHuangguoVideo))
	transport := &huangguoBrowserTransport{
		base: base, router: downloader.proxyRouter, host: configured.Host,
		insecure: downloader.cfg.InsecureTLS, record: downloader.recordDiagnostic,
		clients: make(map[string]browserHTTPClient),
	}
	transport.newClient = transport.createClient
	edge := newEdgeUnlocker(downloader.cfg.dataDir)
	edge.SetAccept(edgePageAcceptedOrGeneric)
	transport.edge = edge
	transport.cfCache = make(map[string]cfUnlockEntry)
	transport.cfFlights = make(map[string]*cfUnlockFlight)
	transport.cfDomainCache = make(map[string]domainClearanceEntry)
	return transport
}

func (transport *huangguoBrowserTransport) matches(request *http.Request) bool {
	if !(request.Method == http.MethodGet || request.Method == http.MethodHead) ||
		(request.URL.Scheme != "http" && request.URL.Scheme != "https") {
		return false
	}
	if strings.EqualFold(request.URL.Host, transport.host) || strings.EqualFold(request.URL.Hostname(), "huangguo.video") {
		return true
	}
	if isHanimeHost(request.URL.Hostname()) || isAvbebeHost(request.URL.Hostname()) {
		return false
	}
	return isAdultBrowserHost(request.URL.Hostname())
}

func (transport *huangguoBrowserTransport) createClient(proxy string) (browserHTTPClient, error) {
	idleTimeout := 90 * time.Second
	options := []tlsclient.HttpClientOption{
		tlsclient.WithClientProfile(profiles.Chrome_150),
		tlsclient.WithRandomTLSExtensionOrder(),
		tlsclient.WithDisableHttp3(),
		tlsclient.WithNotFollowRedirects(),
		tlsclient.WithTimeoutSeconds(45),
		tlsclient.WithProxyUrl(proxy),
		tlsclient.WithCookieJar(tlsclient.NewCookieJar()),
		tlsclient.WithTransportOptions(&tlsclient.TransportOptions{
			IdleConnTimeout: &idleTimeout, MaxIdleConns: 8, MaxIdleConnsPerHost: 4,
			MaxResponseHeaderBytes: 1 << 20,
		}),
	}
	if transport.insecure {
		options = append(options, tlsclient.WithInsecureSkipVerify())
	}
	return tlsclient.NewHttpClient(tlsclient.NewNoopLogger(), options...)
}

func (transport *huangguoBrowserTransport) client(request *http.Request) (browserHTTPClient, error) {
	transport.mu.Lock()
	defer transport.mu.Unlock()
	proxy, err := transport.router.proxy(request)
	if err != nil {
		return nil, err
	}
	proxyURL := ""
	if proxy != nil {
		proxyURL = proxy.String()
	}
	key := request.URL.Scheme + "://" + strings.ToLower(request.URL.Host) + "|" + proxyURL
	if client := transport.clients[key]; client != nil {
		return client, nil
	}
	client, err := transport.newClient(proxyURL)
	if err != nil {
		return nil, err
	}
	if len(transport.clients) >= 8 {
		for key, old := range transport.clients {
			old.CloseIdleConnections()
			delete(transport.clients, key)
			break
		}
	}
	transport.clients[key] = client
	return client, nil
}

func huangguoBrowserHeaders(request *http.Request) fhttp.Header {
	headers := fhttp.Header{
		"sec-ch-ua":                 {`"Chromium";v="150", "Google Chrome";v="150", "Not_A Brand";v="24"`},
		"sec-ch-ua-mobile":          {"?0"},
		"sec-ch-ua-platform":        {`"macOS"`},
		"upgrade-insecure-requests": {"1"},
		"user-agent":                {"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36"},
		"accept":                    {"text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8"},
		"sec-fetch-site":            {"same-origin"},
		"sec-fetch-mode":            {"navigate"},
		"sec-fetch-user":            {"?1"},
		"sec-fetch-dest":            {"document"},
		"accept-language":           {"zh-CN,zh;q=0.9"},
		fhttp.HeaderOrderKey:        {"sec-ch-ua", "sec-ch-ua-mobile", "sec-ch-ua-platform", "upgrade-insecure-requests", "user-agent", "accept", "sec-fetch-site", "sec-fetch-mode", "sec-fetch-user", "sec-fetch-dest", "referer", "accept-encoding", "accept-language", "cookie"},
	}
	if mode := request.Header.Get("Sec-Fetch-Mode"); mode != "" && mode != "navigate" {
		headers["accept"] = []string{firstNonEmpty(request.Header.Get("Accept"), "*/*")}
		headers["sec-fetch-mode"] = []string{mode}
		headers["sec-fetch-dest"] = []string{firstNonEmpty(request.Header.Get("Sec-Fetch-Dest"), "empty")}
		delete(headers, "upgrade-insecure-requests")
		delete(headers, "sec-fetch-user")
	}
	for key, values := range request.Header {
		lower := strings.ToLower(key)
		if _, fixed := headers[lower]; fixed || lower == "host" || lower == "connection" {
			continue
		}
		headers[lower] = append([]string(nil), values...)
	}
	if referer := request.Header.Get("Referer"); referer == "" {
		headers["sec-fetch-site"] = []string{"none"}
	} else if parsed, err := url.Parse(referer); err == nil && !strings.EqualFold(parsed.Host, request.URL.Host) {
		headers["sec-fetch-site"] = []string{"cross-site"}
	}
	return headers
}

func browserHeadersFor(request *http.Request) fhttp.Header {
	if isAdultBrowserHost(request.URL.Hostname()) {
		return missavChrome120Headers(request)
	}
	return huangguoBrowserHeaders(request)
}

func missavChrome120Headers(request *http.Request) fhttp.Header {
	headers := fhttp.Header{
		"sec-ch-ua":                 {`"Google Chrome";v="120", "Not?A_Brand";v="8", "Chromium";v="120"`},
		"sec-ch-ua-mobile":          {"?0"},
		"sec-ch-ua-platform":        {`"Windows"`},
		"upgrade-insecure-requests": {"1"},
		"user-agent":                {"Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"},
		"accept":                    {"text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8"},
		"accept-language":           {"zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7"},
		fhttp.HeaderOrderKey:        {"sec-ch-ua", "sec-ch-ua-mobile", "sec-ch-ua-platform", "upgrade-insecure-requests", "user-agent", "accept", "accept-language", "referer", "cookie"},
	}
	if isJableHost(request.URL.Hostname()) && request.Header.Get("Referer") == "" {
		headers["referer"] = []string{jableBaseURL + "/"}
	}
	if isHanimeHost(request.URL.Hostname()) && request.Header.Get("Referer") == "" {
		headers["referer"] = []string{baseHanime1 + "/"}
	}
	for key, values := range request.Header {
		lower := strings.ToLower(key)
		if _, fixed := headers[lower]; fixed || lower == "host" || lower == "connection" {
			continue
		}
		headers[lower] = append([]string(nil), values...)
	}
	return headers
}

func standardBrowserHeaders(headers fhttp.Header) http.Header {
	result := make(http.Header, len(headers))
	for key, values := range headers {
		result[http.CanonicalHeaderKey(key)] = append([]string(nil), values...)
	}
	return result
}

func (transport *huangguoBrowserTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	if !transport.matches(request) {
		return transport.base.RoundTrip(request)
	}
	if isAdultEdgeHost(request.URL.Hostname()) && transport.edge != nil && isDocumentPageRequest(request) {
		html, _, err := transport.unlockOrigin(request.Context(), request.URL.String())
		if err != nil {
			if transport.record != nil {
				transport.record(diagnosticEvent{Event: "network.edge_fallback", Level: "warn", Source: providerSourceForURL(request.URL.String()),
					Host: request.URL.Hostname(), Client: "edge-cdp",
					Message: "Edge browser page failed, falling back to TLS HTTP: " + err.Error()})
			}
		} else {
			if transport.record != nil {
				transport.record(diagnosticEvent{Event: "network.edge_unlock", Level: "info", Source: providerSourceForURL(request.URL.String()),
					Host: request.URL.Hostname(), HTTPStatus: 200, Client: "edge-cdp",
					ResponseType: "text/html", Message: "Adult source Edge browser unlock page fetched"})
			}
			return &http.Response{
				Status: "200 OK", StatusCode: http.StatusOK, Proto: "HTTP/2.0", ProtoMajor: 2,
				Header: http.Header{"Content-Type": {"text/html; charset=UTF-8"}},
				Body:   io.NopCloser(strings.NewReader(html)), Request: request,
			}, nil
		}
	}
	if isTnmrHost(request.URL.Hostname()) && transport.edge != nil && isBrowserMediaSegmentRequest(request) {
		body, contentType, tnmrErr := transport.tnmrEdgeFetch(request)
		if tnmrErr == nil {
			if transport.record != nil {
				transport.record(diagnosticEvent{Event: "network.edge_unlock", Level: "info", Source: providerSourceForURL(request.URL.String()),
					Host: request.URL.Hostname(), HTTPStatus: 200, Client: "edge-cdp",
					ResponseType: contentType, Message: "tnmr.org 頁內 fetch 取得播放串流"})
			}
			return &http.Response{
				Status: "200 OK", StatusCode: http.StatusOK, Proto: "HTTP/2.0", ProtoMajor: 2,
				Header: http.Header{"Content-Type": {contentType}},
				Body:   io.NopCloser(bytes.NewReader(body)), Request: request,
			}, nil
		}
		if transport.record != nil {
			transport.record(diagnosticEvent{Event: "network.edge_fallback", Level: "warn", Source: providerSourceForURL(request.URL.String()),
				Host: request.URL.Hostname(), Client: "edge-cdp",
				Message: "tnmr.org 頁內 fetch 失敗，回落 TLS HTTP: " + tnmrErr.Error()})
		}
	}
	client, err := transport.client(request)
	if err != nil {
		return nil, fmt.Errorf("黄果浏覽器客戶端初始化失敗：%w", publicError(err))
	}
	upstream, err := fhttp.NewRequestWithContext(request.Context(), request.Method, request.URL.String(), request.Body)
	if err != nil {
		return nil, err
	}
	upstream.Header = browserHeadersFor(request)
	upstream.Host = request.Host
	upstream.ContentLength = request.ContentLength
	upstream.GetBody = request.GetBody
	response, err := client.Do(upstream)
	if err != nil {
		if response != nil && response.Body != nil {
			response.Body.Close()
		}
		return nil, publicError(err)
	}
	cfBody, cfReadErr := io.ReadAll(io.LimitReader(response.Body, 1<<20))
	response.Body.Close()
	cfHit := response.StatusCode == http.StatusForbidden || response.StatusCode == http.StatusServiceUnavailable || response.StatusCode == http.StatusTooManyRequests ||
		strings.EqualFold(response.Header.Get("Cf-Mitigated"), "challenge") ||
		bytes.Contains(cfBody, []byte("Just a moment")) || bytes.Contains(cfBody, []byte("chl_page")) || bytes.Contains(cfBody, []byte("cf-mitigated")) || bytes.Contains(cfBody, []byte("正在執行安全驗證")) ||
		bytes.Contains(cfBody, []byte("window._cf_chl_opt")) || bytes.Contains(cfBody, []byte("/cdn-cgi/challenge-platform")) || bytes.Contains(cfBody, []byte("請完成安全驗證")) ||
		(response.StatusCode == http.StatusOK && isBrowserMediaSegmentRequest(request) &&
			(strings.Contains(strings.ToLower(response.Header.Get("Content-Type")), "text/html") || bytes.Contains(cfBody, []byte("<html"))))
	if cfHit && transport.edge != nil && (isHuangguoVideoHost(request.URL.Hostname()) || isMissavHost(request.URL.Hostname()) || isJableHost(request.URL.Hostname()) || isAdultEdgeHost(request.URL.Hostname()) || isJav18CDNHost(request.URL.Hostname())) {
		ctx := request.Context()
		target := request.URL.String()
		var edgeHTML string
		var cookies []string
		if cachedHTML, cachedCookies, cacheErr := transport.cachedUnlock(ctx, target); cacheErr == nil && cachedHTML != "" {
			edgeHTML, cookies = cachedHTML, cachedCookies
		} else {
			unlockHTML, unlockCookies, unlockErr := transport.unlockOrigin(ctx, target)
			if unlockErr != nil {
				if transport.record != nil {
					transport.record(diagnosticEvent{Event: "network.edge_fallback", Level: "warn", Source: providerSourceForURL(target),
						Host: request.URL.Hostname(), Client: "edge-cdp",
						Message: "Edge browser page failed, falling back to TLS HTTP: " + unlockErr.Error()})
				}
			} else {
				edgeHTML, cookies = unlockHTML, unlockCookies
				if transport.record != nil {
					transport.record(diagnosticEvent{Event: "network.edge_unlock", Level: "info", Source: providerSourceForURL(target),
						Host: request.URL.Hostname(), HTTPStatus: 200, Client: "edge-cdp",
						ResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})
				}
			}
		}
		if len(cookies) == 0 {
			cookies = transport.domainClearance(request.URL.Hostname())
		}
		if edgeHTML != "" && isDocumentPageRequest(request) {
			if len(cookies) > 0 {
				retry, retryErr := fhttp.NewRequestWithContext(ctx, request.Method, target, request.Body)
				if retryErr == nil {
					retry.Header = browserHeadersFor(request)
					retry.Header.Set("cookie", strings.Join(cookies, "; "))
					retry.Host = request.Host
					retry.ContentLength = request.ContentLength
					retry.GetBody = request.GetBody
					if retryResponse, retryErr2 := client.Do(retry); retryErr2 == nil &&
						(retryResponse.StatusCode == http.StatusOK || retryResponse.StatusCode == http.StatusPartialContent) &&
						!strings.Contains(strings.ToLower(retryResponse.Header.Get("Content-Type")), "text/html") {
						return transport.finishBrowserResponse(request, retryResponse)
					}
				}
			}
			return &http.Response{
				Status: "200 OK", StatusCode: http.StatusOK, Proto: "HTTP/2.0", ProtoMajor: 2,
				Header: http.Header{"Content-Type": {"text/html; charset=UTF-8"}},
				Body:   io.NopCloser(strings.NewReader(edgeHTML)), Request: request,
			}, nil
		}
	}
	if cfReadErr == nil && len(cfBody) > 0 {
		response.Body = io.NopCloser(bytes.NewReader(cfBody))
		response.ContentLength = int64(len(cfBody))
	}
	return transport.finishBrowserResponse(request, response)
}

func (transport *huangguoBrowserTransport) cachedUnlock(ctx context.Context, targetURL string) (string, []string, error) {
	origin := deriveOrigin(targetURL)
	transport.cfMu.Lock()
	defer transport.cfMu.Unlock()
	entry, ok := transport.cfCache[origin]
	if !ok || time.Now().After(entry.expires) || entry.html == "" {
		return "", nil, errors.New("尚無共享的 CF 解封快取")
	}
	return entry.html, entry.cookies, nil
}

func (transport *huangguoBrowserTransport) unlockOrigin(ctx context.Context, targetURL string) (string, []string, error) {
	origin := deriveOrigin(targetURL)
	transport.cfMu.Lock()
	if entry, ok := transport.cfCache[origin]; ok && time.Now().Before(entry.expires) && entry.html != "" {
		defer transport.cfMu.Unlock()
		return entry.html, entry.cookies, nil
	}
	if flight, ok := transport.cfFlights[origin]; ok {
		transport.cfMu.Unlock()
		select {
		case <-flight.done:
			return flight.html, flight.cookies, flight.err
		case <-ctx.Done():
			return "", nil, ctx.Err()
		}
	}
	flight := &cfUnlockFlight{done: make(chan struct{})}
	transport.cfFlights[origin] = flight
	transport.cfMu.Unlock()
	defer func() {
		transport.cfMu.Lock()
		delete(transport.cfFlights, origin)
		transport.cfMu.Unlock()
	}()
	html, err := transport.edge.fetchPage(ctx, targetURL)
	var cookies []string
	if err == nil {
		if got, cookieErr := transport.edge.clearanceCookies(ctx, targetURL); cookieErr == nil && len(got) > 0 {
			cookies = got
		}
	}
	flight.html, flight.cookies, flight.err = html, cookies, err
	close(flight.done)
	if err == nil && html != "" {
		transport.cfMu.Lock()
		transport.cfCache[origin] = cfUnlockEntry{html: html, cookies: cookies, expires: time.Now().Add(10 * time.Minute)}
		transport.cfMu.Unlock()
	}
	if len(cookies) > 0 {
		if parsed, parseErr := url.Parse(targetURL); parseErr == nil {
			transport.storeDomainClearance(parsed.Hostname(), cookies)
		}
	}
	return html, cookies, err
}

var sharedClearancePool sync.Map

type sharedClearanceEntry struct {
	cookies []string
	expires time.Time
}

func storeSharedClearance(hostname string, cookies []string) {
	key := registrableDomainKey(hostname)
	if key == "" || len(cookies) == 0 {
		return
	}
	sharedClearancePool.Store(key, sharedClearanceEntry{cookies: cookies, expires: time.Now().Add(10 * time.Minute)})
}

func sharedDomainClearance(hostname string) []string {
	key := registrableDomainKey(hostname)
	if key == "" {
		return nil
	}
	if raw, ok := sharedClearancePool.Load(key); ok {
		if entry, ok := raw.(sharedClearanceEntry); ok && time.Now().Before(entry.expires) && len(entry.cookies) > 0 {
			return entry.cookies
		}
	}
	return nil
}

func registrableDomainKey(hostname string) string {
	host := strings.ToLower(strings.TrimPrefix(strings.TrimSpace(hostname), "www."))
	labels := strings.Split(host, ".")
	if len(labels) < 2 {
		return ""
	}
	return strings.Join(labels[len(labels)-2:], ".")
}

func (transport *huangguoBrowserTransport) domainClearance(hostname string) []string {
	key := registrableDomainKey(hostname)
	if key == "" {
		return nil
	}
	transport.cfDomainMu.Lock()
	defer transport.cfDomainMu.Unlock()
	entry, ok := transport.cfDomainCache[key]
	if !ok {
		return sharedDomainClearance(hostname)
	}
	if time.Now().After(entry.expires) || len(entry.cookies) == 0 {
		return nil
	}
	return entry.cookies
}

func (transport *huangguoBrowserTransport) storeDomainClearance(hostname string, cookies []string) {
	key := registrableDomainKey(hostname)
	if key == "" || len(cookies) == 0 {
		return
	}
	transport.cfDomainMu.Lock()
	defer transport.cfDomainMu.Unlock()
	if transport.cfDomainCache == nil {
		transport.cfDomainCache = make(map[string]domainClearanceEntry)
	}
	expires := time.Now().Add(10 * time.Minute)
	transport.cfDomainCache[key] = domainClearanceEntry{cookies: cookies, expires: expires}
	sharedClearancePool.Store(key, sharedClearanceEntry{cookies: cookies, expires: expires})
}

func (transport *huangguoBrowserTransport) finishBrowserResponse(request *http.Request, response *fhttp.Response) (*http.Response, error) {
	result := &http.Response{
		Status: response.Status, StatusCode: response.StatusCode,
		Proto: response.Proto, ProtoMajor: response.ProtoMajor, ProtoMinor: response.ProtoMinor,
		Header: standardBrowserHeaders(response.Header), Body: response.Body,
		ContentLength: response.ContentLength, TransferEncoding: response.TransferEncoding,
		Close: response.Close, Uncompressed: response.Uncompressed,
		Trailer: standardBrowserHeaders(response.Trailer), Request: request,
	}
	if state := response.TLS; state != nil {
		result.TLS = &tls.ConnectionState{Version: state.Version, HandshakeComplete: state.HandshakeComplete,
			DidResume: state.DidResume, CipherSuite: state.CipherSuite, NegotiatedProtocol: state.NegotiatedProtocol,
			ServerName: state.ServerName, PeerCertificates: state.PeerCertificates, VerifiedChains: state.VerifiedChains}
	}
	if transport.record != nil {
		level := "info"
		if result.StatusCode >= 400 || strings.EqualFold(result.Header.Get("Cf-Mitigated"), "challenge") {
			level = "warning"
		}
		transport.record(diagnosticEvent{Event: "network.browser_request", Level: level, Source: sourceHuangguoVideo,
			Host: request.URL.Hostname(), HTTPStatus: result.StatusCode, Client: huangguoBrowserProfile,
			Protocol: result.Proto, CFRay: truncate(result.Header.Get("Cf-Ray"), 128),
			ResponseType: truncate(result.Header.Get("Content-Type"), 128), Message: "黄果浏覽器指纹請求完成"})
	}
	return result, nil
}

func (transport *huangguoBrowserTransport) CloseIdleConnections() {
	transport.mu.Lock()
	for key, client := range transport.clients {
		client.CloseIdleConnections()
		delete(transport.clients, key)
	}
	transport.mu.Unlock()
	if closer, ok := transport.base.(interface{ CloseIdleConnections() }); ok {
		closer.CloseIdleConnections()
	}
}

func isDocumentPageRequest(request *http.Request) bool {
	if isBrowserMediaSegmentRequest(request) {
		return false
	}
	lowerPath := strings.ToLower(request.URL.Path)
	for _, marker := range []string{"/api/", "admin-ajax", ".json", "/m3u8"} {
		if strings.Contains(lowerPath, marker) {
			return false
		}
	}
	accept := strings.ToLower(request.Header.Get("Accept"))
	return accept == "" || accept == "*/*" || strings.Contains(accept, "text/html")
}

func isBrowserMediaSegmentRequest(request *http.Request) bool {
	path := strings.ToLower(request.URL.Path)
	for _, suffix := range []string{".m3u8", ".ts", ".mp4", ".m4s", ".flv", ".mpd", ".mov"} {
		if strings.HasSuffix(path, suffix) {
			return true
		}
	}
	return false
}

func isHuangguoVideoHost(hostname string) bool {
	lower := strings.ToLower(strings.TrimSpace(hostname))
	return lower == "huangguo.video" || strings.HasSuffix(lower, ".huangguo.video")
}

func (transport *huangguoBrowserTransport) tnmrEdgeFetch(request *http.Request) ([]byte, string, error) {
	ctx := request.Context()
	unlocker, ok := transport.edge.(*edgeUnlocker)
	if !ok {
		return nil, "", errors.New("tnmr.org Edge 頁內取流不可用")
	}
	if err := unlocker.ensureBrowser(ctx); err != nil {
		return nil, "", err
	}
	conn, err := dialCDP(unlocker.wsHost, unlocker.wsPath)
	if err != nil {
		return nil, "", err
	}
	defer conn.close()
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": "https://hayav.com/"}); err != nil {
		return nil, "", err
	}
	time.Sleep(6 * time.Second)
	rangeJS := ""
	if rangeHeader := request.Header.Get("Range"); rangeHeader != "" {
		rangeJS = `,headers:{"Range":"` + rangeHeader + `"}`
	}
	expr := `(async()=>{try{const response=await fetch("` + request.URL.String() + `"` + rangeJS + `);if(!response.ok)return "http "+response.status;const buf=await response.arrayBuffer();const bytes=new Uint8Array(buf);let s="";for(let i=0;i<bytes.length;i+=0x8000){s+=String.fromCharCode.apply(null,bytes.subarray(i,i+0x8000));}return "b64:"+btoa(s);}catch(e){return "err:"+e.message;}})()`
	value, err := conn.evaluate(ctx, expr)
	if err != nil {
		return nil, "", err
	}
	if strings.HasPrefix(value, "http ") || strings.HasPrefix(value, "err:") {
		return nil, "", errors.New(value)
	}
	if !strings.HasPrefix(value, "b64:") {
		return nil, "", errors.New("tnmr.org 頁內 fetch 回傳格式異常")
	}
	decoded, err := base64.StdEncoding.DecodeString(value[len("b64:"):])
	if err != nil {
		return nil, "", err
	}
	contentType := "application/octet-stream"
	lowerPath := strings.ToLower(request.URL.Path)
	switch {
	case strings.HasSuffix(lowerPath, ".m3u8"):
		contentType = "application/vnd.apple.mpegurl"
	case strings.HasSuffix(lowerPath, ".ts"):
		contentType = "video/mp2t"
	case strings.HasSuffix(lowerPath, ".mp4"):
		contentType = "video/mp4"
	}
	return decoded, contentType, nil
}
