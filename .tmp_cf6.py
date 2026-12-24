import io
def edit(p, old, new, count=1):
    s = io.open(p, encoding="utf-8", newline="").read()
    assert s.count(old) >= count, (p, old[:60])
    s = s.replace(old, new, count)
    io.open(p, "w", encoding="utf-8", newline="").write(s)

B = r"C:\ai\code\ai_watcher\native\core\network_browser.go"
E = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"

old1 = '''		bytes.Contains(cfBody, []byte("Just a moment")) || bytes.Contains(cfBody, []byte("chl_page")) || bytes.Contains(cfBody, []byte("cf-mitigated")) || bytes.Contains(cfBody, []byte("正在執行安全驗證"))'''
new1 = '''		bytes.Contains(cfBody, []byte("Just a moment")) || bytes.Contains(cfBody, []byte("chl_page")) || bytes.Contains(cfBody, []byte("cf-mitigated")) || bytes.Contains(cfBody, []byte("正在執行安全驗證")) ||
		bytes.Contains(cfBody, []byte("window._cf_chl_opt")) || bytes.Contains(cfBody, []byte("/cdn-cgi/challenge-platform")) || bytes.Contains(cfBody, []byte("請完成安全驗證")) ||
		(response.StatusCode == http.StatusOK && isBrowserMediaSegmentRequest(request) &&
			(strings.Contains(strings.ToLower(response.Header.Get("Content-Type")), "text/html") || bytes.Contains(cfBody, []byte("<html"))))'''
edit(B, old1, new1)

old2 = '''				ResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})
			}
			return &http.Response{'''
new2 = '''				ResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})
			}
			if cookies, cookieErr := transport.edge.clearanceCookies(request.Context(), request.URL.String()); cookieErr == nil && len(cookies) > 0 {
				retry, retryErr := fhttp.NewRequestWithContext(request.Context(), request.Method, request.URL.String(), request.Body)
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
			return &http.Response{'''
edit(B, old2, new2)

old3 = '''	if cfReadErr == nil && len(cfBody) > 0 {
		response.Body = io.NopCloser(bytes.NewReader(cfBody))
		response.ContentLength = int64(len(cfBody))
	}
	result := &http.Response{'''
new3 = '''	if cfReadErr == nil && len(cfBody) > 0 {
		response.Body = io.NopCloser(bytes.NewReader(cfBody))
		response.ContentLength = int64(len(cfBody))
	}
	return transport.finishBrowserResponse(request, response)
}

func (transport *huangguoBrowserTransport) finishBrowserResponse(request *http.Request, response *fhttp.Response) (*http.Response, error) {
	result := &http.Response{'''
edit(B, old3, new3)

old4 = '''func isHuangguoVideoHost(hostname string) bool {'''
new4 = '''func isBrowserMediaSegmentRequest(request *http.Request) bool {
	path := strings.ToLower(request.URL.Path)
	for _, suffix := range []string{".m3u8", ".ts", ".mp4", ".m4s", ".flv", ".mpd", ".mov"} {
		if strings.HasSuffix(path, suffix) {
			return true
		}
	}
	return false
}

func isHuangguoVideoHost(hostname string) bool {'''
edit(B, old4, new4)

old5 = '''func (u *edgeUnlocker) shutdown() {'''
new5 = '''func (u *edgeUnlocker) clearanceCookies(ctx context.Context, targetURL string) ([]string, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if !u.available() {
		return nil, errors.New("該站源需要 Windows Edge 瀏覽器解封")
	}
	if err := u.ensureBrowser(ctx); err != nil {
		return nil, err
	}
	u.lastUse = time.Now()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		return nil, err
	}
	defer conn.close()
	origin := deriveOrigin(targetURL)
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {
		return nil, err
	}
	deadline := time.Now().Add(edgeUnlockMaxWait)
	for time.Now().Before(deadline) {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		default:
		}
		time.Sleep(edgeUnlockPollInterval)
		cookies, cookieErr := conn.cookies(ctx, origin)
		if cookieErr == nil && hasCFClearance(cookies) {
			return cookies, nil
		}
	}
	return nil, errors.New("Edge 未取得 CF 通行 Cookie")
}

func (u *edgeUnlocker) shutdown() {'''
edit(E, old5, new5)

old6 = '''	if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") ||
		strings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") {
		return false
	}'''
new6 = '''	if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") ||
		strings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") ||
		strings.Contains(html, "window._cf_chl_opt") || strings.Contains(html, "/cdn-cgi/challenge-platform") ||
		strings.Contains(html, "請完成安全驗證") {
		return false
	}'''
edit(E, old6, new6)
print("edits ok")
