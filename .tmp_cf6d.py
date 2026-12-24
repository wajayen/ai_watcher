import io
def edit(p, old, new):
    s = io.open(p, encoding="utf-8", newline="").read()
    assert s.count(old) == 1, (p, old[:50], s.count(old))
    io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))

B = r"C:\ai\code\ai_watcher\native\core\network_browser.go"
E = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"

edit(B,
'\t\t\t\t\tResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})\r\n\t\t\t}\r\n\t\t\treturn &http.Response{',
'\t\t\t\t\tResponseType: "text/html", Message: "成人站源 Edge browser unlock page fetched"})\r\n\t\t\t}\r\n\t\t\tif cookies, cookieErr := transport.edge.clearanceCookies(request.Context(), request.URL.String()); cookieErr == nil && len(cookies) > 0 {\r\n\t\t\t\tretry, retryErr := fhttp.NewRequestWithContext(request.Context(), request.Method, request.URL.String(), request.Body)\r\n\t\t\t\tif retryErr == nil {\r\n\t\t\t\t\tretry.Header = browserHeadersFor(request)\r\n\t\t\t\t\tretry.Header.Set("cookie", strings.Join(cookies, "; "))\r\n\t\t\t\t\tretry.Host = request.Host\r\n\t\t\t\t\tretry.ContentLength = request.ContentLength\r\n\t\t\t\t\tretry.GetBody = request.GetBody\r\n\t\t\t\t\tif retryResponse, retryErr2 := client.Do(retry); retryErr2 == nil &&\r\n\t\t\t\t\t\t(retryResponse.StatusCode == http.StatusOK || retryResponse.StatusCode == http.StatusPartialContent) &&\r\n\t\t\t\t\t\t!strings.Contains(strings.ToLower(retryResponse.Header.Get("Content-Type")), "text/html") {\r\n\t\t\t\t\t\treturn transport.finishBrowserResponse(request, retryResponse)\r\n\t\t\t\t\t}\r\n\t\t\t\t}\r\n\t\t\t}\r\n\t\t\treturn &http.Response{')

edit(B,
'\t}\r\n\tresult := &http.Response{\r\n\t\tStatus: response.Status, StatusCode: response.StatusCode,',
'\t}\r\n\treturn transport.finishBrowserResponse(request, response)\r\n}\r\n\r\nfunc (transport *huangguoBrowserTransport) finishBrowserResponse(request *http.Request, response *fhttp.Response) (*http.Response, error) {\r\n\tresult := &http.Response{\r\n\t\tStatus: response.Status, StatusCode: response.StatusCode,')

edit(B,
'func isHuangguoVideoHost(hostname string) bool {',
'func isBrowserMediaSegmentRequest(request *http.Request) bool {\r\n\tpath := strings.ToLower(request.URL.Path)\r\n\tfor _, suffix := range []string{".m3u8", ".ts", ".mp4", ".m4s", ".flv", ".mpd", ".mov"} {\r\n\t\tif strings.HasSuffix(path, suffix) {\r\n\t\t\treturn true\r\n\t\t}\r\n\t}\r\n\treturn false\r\n}\r\n\r\nfunc isHuangguoVideoHost(hostname string) bool {')

edit(E,
'func (u *edgeUnlocker) shutdown() {',
'func (u *edgeUnlocker) clearanceCookies(ctx context.Context, targetURL string) ([]string, error) {\r\n\tu.mu.Lock()\r\n\tdefer u.mu.Unlock()\r\n\tif !u.available() {\r\n\t\treturn nil, errors.New("該站源需要 Windows Edge 瀏覽器解封")\r\n\t}\r\n\tif err := u.ensureBrowser(ctx); err != nil {\r\n\t\treturn nil, err\r\n\t}\r\n\tu.lastUse = time.Now()\r\n\tconn, err := dialCDP(u.wsHost, u.wsPath)\r\n\tif err != nil {\r\n\t\treturn nil, err\r\n\t}\r\n\tdefer conn.close()\r\n\torigin := deriveOrigin(targetURL)\r\n\tif err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {\r\n\t\treturn nil, err\r\n\t}\r\n\tdeadline := time.Now().Add(edgeUnlockMaxWait)\r\n\tfor time.Now().Before(deadline) {\r\n\t\tselect {\r\n\t\tcase <-ctx.Done():\r\n\t\t\treturn nil, ctx.Err()\r\n\t\tdefault:\r\n\t\t}\r\n\t\ttime.Sleep(edgeUnlockPollInterval)\r\n\t\tcookies, cookieErr := conn.cookies(ctx, origin)\r\n\t\tif cookieErr == nil && hasCFClearance(cookies) {\r\n\t\t\treturn cookies, nil\r\n\t\t}\r\n\t}\r\n\treturn nil, errors.New("Edge 未取得 CF 通行 Cookie")\r\n}\r\n\r\nfunc (u *edgeUnlocker) shutdown() {')

edit(E,
'\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") {\r\n\t\treturn false\r\n\t}',
'\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") ||\r\n\t\tstrings.Contains(html, "window._cf_chl_opt") || strings.Contains(html, "/cdn-cgi/challenge-platform") ||\r\n\t\tstrings.Contains(html, "請完成安全驗證") {\r\n\t\treturn false\r\n\t}')
print("edits ok")
