import pathlib, io

p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
s = p.read_text(encoding="utf-8")
assert '"missav.ws", "jable.tv", "18jav.tv", "hanime1.me", "avbebe.com",' in s
s = s.replace('"missav.ws", "jable.tv", "18jav.tv", "hanime1.me", "avbebe.com",',
              '"missav.ws", "jable.tv", "18jav.tv", "hanime1.me", "avbebe.com", "tnmr.org",')
anchor = 'func isAdultEdgeHost(hostname string) bool {'
assert anchor in s
isTnmr = '''func isTnmrHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "tnmr.org" || strings.HasSuffix(host, ".tnmr.org")
}

'''
s = s.replace(anchor, isTnmr + anchor)
p.write_text(s, encoding="utf-8")

p2 = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_browser.go")
s2 = p2.read_text(encoding="utf-8")
assert '\t"errors"\n' in s2
s2 = s2.replace('\t"errors"\n', '\t"encoding/base64"\n\t"errors"\n', 1)
anchor2 = '\tclient, err := transport.client(request)\n'
assert anchor2 in s2
tnmrBranch = '''	if isTnmrHost(request.URL.Hostname()) && transport.edge != nil && isBrowserMediaSegmentRequest(request) {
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
'''
s2 = s2.replace(anchor2, tnmrBranch + anchor2, 1)
# append tnmrEdgeFetch at end of file
s2 += '''
func (transport *huangguoBrowserTransport) tnmrEdgeFetch(request *http.Request) ([]byte, string, error) {
	ctx := request.Context()
	if err := transport.edge.ensureBrowser(ctx); err != nil {
		return nil, "", err
	}
	conn, err := dialCDP(transport.edge.wsHost, transport.edge.wsPath)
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
'''
p2.write_text(s2, encoding="utf-8")
print("patched ok")
