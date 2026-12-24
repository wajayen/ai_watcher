import io
p = r"C:\ai\code\ai_watcher\native\core\network_browser.go"
s = io.open(p, encoding="utf-8", newline="").read()

anchor = '\t\t\t\t\tResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})\n\t\t\t}\n\t\t\treturn &http.Response{'
assert s.count(anchor) == 1, s.count(anchor)
insert = '''\t\t\t\t\tResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})\n\t\t\t}\n\t\t\tif cookies, cookieErr := transport.edge.clearanceCookies(request.Context(), request.URL.String()); cookieErr == nil && len(cookies) > 0 {\n\t\t\t\tretry, retryErr := fhttp.NewRequestWithContext(request.Context(), request.Method, request.URL.String(), request.Body)\n\t\t\t\tif retryErr == nil {\n\t\t\t\t\tretry.Header = browserHeadersFor(request)\n\t\t\t\t\tretry.Header.Set("cookie", strings.Join(cookies, "; "))\n\t\t\t\t\tretry.Host = request.Host\n\t\t\t\t\tretry.ContentLength = request.ContentLength\n\t\t\t\t\tretry.GetBody = request.GetBody\n\t\t\t\t\tif retryResponse, retryErr2 := client.Do(retry); retryErr2 == nil &&\n\t\t\t\t\t\t(retryResponse.StatusCode == http.StatusOK || retryResponse.StatusCode == http.StatusPartialContent) &&\n\t\t\t\t\t\t!strings.Contains(strings.ToLower(retryResponse.Header.Get("Content-Type")), "text/html") {\n\t\t\t\t\t\treturn transport.finishBrowserResponse(request, retryResponse)\n\t\t\t\t\t}\n\t\t\t\t}\n\t\t\t}\n\t\t\treturn &http.Response{'''
s = s.replace(anchor, insert, 1)

anchor3 = '\t}\n\tresult := &http.Response{\n\t\tStatus: response.Status, StatusCode: response.StatusCode,'
assert s.count(anchor3) == 1, s.count(anchor3)
s = s.replace(anchor3, '''\t}
\treturn transport.finishBrowserResponse(request, response)
}

func (transport *huangguoBrowserTransport) finishBrowserResponse(request *http.Request, response *fhttp.Response) (*http.Response, error) {
\tresult := &http.Response{
\t\tStatus: response.Status, StatusCode: response.StatusCode,''', 1)

anchor4 = 'func isHuangguoVideoHost(hostname string) bool {'
assert s.count(anchor4) == 1
s = s.replace(anchor4, '''func isBrowserMediaSegmentRequest(request *http.Request) bool {
\tpath := strings.ToLower(request.URL.Path)
\tfor _, suffix := range []string{".m3u8", ".ts", ".mp4", ".m4s", ".flv", ".mpd", ".mov"} {
\t\tif strings.HasSuffix(path, suffix) {
\t\t\treturn true
\t\t}
\t}
\treturn false
}

func isHuangguoVideoHost(hostname string) bool {''', 1)
io.open(p, "w", encoding="utf-8", newline="").write(s)

p2 = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"
s2 = io.open(p2, encoding="utf-8", newline="").read()
a5 = 'func (u *edgeUnlocker) shutdown() {'
assert s2.count(a5) == 1
s2 = s2.replace(a5, '''func (u *edgeUnlocker) clearanceCookies(ctx context.Context, targetURL string) ([]string, error) {
\tu.mu.Lock()
\tdefer u.mu.Unlock()
\tif !u.available() {
\t\treturn nil, errors.New("該站源需要 Windows Edge 瀏覽器解封")
\t}
\tif err := u.ensureBrowser(ctx); err != nil {
\t\treturn nil, err
\t}
\tu.lastUse = time.Now()
\tconn, err := dialCDP(u.wsHost, u.wsPath)
\tif err != nil {
\t\treturn nil, err
\t}
\tdefer conn.close()
\torigin := deriveOrigin(targetURL)
\tif err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {
\t\treturn nil, err
\t}
\tdeadline := time.Now().Add(edgeUnlockMaxWait)
\tfor time.Now().Before(deadline) {
\t\tselect {
\t\tcase <-ctx.Done():
\t\t\treturn nil, ctx.Err()
\t\tdefault:
\t\t}
\t\ttime.Sleep(edgeUnlockPollInterval)
\t\tcookies, cookieErr := conn.cookies(ctx, origin)
\t\tif cookieErr == nil && hasCFClearance(cookies) {
\t\t\treturn cookies, nil
\t\t}
\t}
\treturn nil, errors.New("Edge 未取得 CF 通行 Cookie")
}

func (u *edgeUnlocker) shutdown() {''', 1)

a6 = '''\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") {
\t\treturn false
\t}'''
assert s2.count(a6) == 1, s2.count(a6)
s2 = s2.replace(a6, '''\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") ||
\t\tstrings.Contains(html, "window._cf_chl_opt") || strings.Contains(html, "/cdn-cgi/challenge-platform") ||
\t\tstrings.Contains(html, "請完成安全驗證") {
\t\treturn false
\t}''', 1)
io.open(p2, "w", encoding="utf-8", newline="").write(s2)
print("edits ok")
