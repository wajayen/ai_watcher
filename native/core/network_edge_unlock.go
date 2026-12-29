package core

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"time"
)

const (
	edgeUnlockPollInterval = 4 * time.Second
	edgeUnlockMaxWait      = 45 * time.Second
	edgePagePollInterval   = 3 * time.Second
	edgePageMaxWait        = 30 * time.Second
	edgeBrowserIdleLimit   = 10 * time.Minute
)

type edgeUnlocker struct {
	mu       sync.Mutex
	dir      string
	edgePath string
	cmd      *exec.Cmd
	port     int
	wsHost   string
	wsPath   string
	lastUse  time.Time
	accept   func(targetURL, href, html string) bool
}

func newEdgeUnlocker(directory string) *edgeUnlocker {
	return &edgeUnlocker{dir: filepath.Join(directory, "edge18jav")}
}

func (u *edgeUnlocker) available() bool { return runtime.GOOS == "windows" }

func is18JavHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "18jav.tv" || host == "www.18jav.tv"
}

func isMissavHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "missav.ws" || strings.HasSuffix(host, ".missav.ws")
}

func isHanimeHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "hanime1.me" || strings.HasSuffix(host, ".hanime1.me")
}

func isAvbebeHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "avbebe.com" || strings.HasSuffix(host, ".avbebe.com")
}

func isJableHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "jable.tv" || strings.HasSuffix(host, ".jable.tv")
}

var adultEdgeDomains = []string{
	"goodav17.com",
	"hayav.com",
	"www1.ikanbot.com",
	"missav.ws", "jable.tv", "18jav.tv", "hanime1.me", "avbebe.com", "tnmr.org",
}

func isTnmrHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "tnmr.org" || strings.HasSuffix(host, ".tnmr.org")
}

func isAdultEdgeHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	for _, domain := range adultEdgeDomains {
		if host == domain || strings.HasSuffix(host, "."+domain) {
			return true
		}
	}
	return false
}

func isJav18CDNHost(hostname string) bool {
	lower := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return lower == "hshdkshd.com" || strings.HasSuffix(lower, ".hshdkshd.com") ||
		lower == "cdnlab.live" || strings.HasSuffix(lower, ".cdnlab.live") ||
		lower == "cdn.18jav.tv" || strings.HasSuffix(lower, ".cdn.18jav.tv")
}

func isAdultBrowserHost(hostname string) bool {
	return isMissavHost(hostname) || isJableHost(hostname) || isAdultEdgeHost(hostname) || isJav18CDNHost(hostname)
}

func (u *edgeUnlocker) locateEdge() error {
	if u.edgePath != "" {
		return nil
	}
	candidates := []string{
		`C:\ai\sdk\chrome-for-testing\chrome-win64\chrome.exe`,
		`C:\Program Files\Google\Chrome\Application\chrome.exe`,
		`C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`,
		`C:\Program Files\Microsoft\Edge\Application\msedge.exe`,
	}
	if override := os.Getenv("AI_WATCHER_EDGE_PATH"); override != "" {
		candidates = append([]string{override}, candidates...)
	}
	for _, candidate := range candidates {
		if info, err := os.Stat(candidate); err == nil && !info.IsDir() {
			u.edgePath = candidate
			return nil
		}
	}
	return errors.New("Microsoft Edge  unable to locate")
}

func (u *edgeUnlocker) ensureBrowser(ctx context.Context) error {
	if u.cmd != nil && u.cmd.Process != nil {
		if time.Since(u.lastUse) < edgeBrowserIdleLimit {
			return nil
		}
		u.shutdown()
	}
	if err := u.locateEdge(); err != nil {
		return err
	}
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return err
	}
	port := listener.Addr().(*net.TCPAddr).Port
	listener.Close()
	if err := u.killStaleBrowserProcesses(); err != nil {
		return err
	}
	if err := os.MkdirAll(u.dir, 0700); err != nil {
		return err
	}
	cmd := exec.Command(u.edgePath,
		fmt.Sprintf("--remote-debugging-port=%d", port),
		"--remote-allow-origins=*",
		"--user-data-dir="+u.dir,
		"--window-position=-32000,-32000",
		"--window-size=1280,860",
		"--no-first-run",
		"about:blank")
	cmd.Stdout = nil
	cmd.Stderr = nil
	if err := cmd.Start(); err != nil {
		return err
	}
	u.cmd = cmd
	u.port = port
	deadline := time.Now().Add(30 * time.Second)
	var lastErr error
	for attempt := 0; attempt < 2 && lastErr == nil; attempt++ {
		if attempt > 0 {
			u.shutdown()
			_ = os.RemoveAll(u.dir)
		}
		lastErr = u.launchAndDiscover(ctx, deadline, attempt > 0)
		if lastErr != nil && attempt == 0 {
			// Full flags intermittently drop the debug port; retry minimal.
			u.shutdown()
			_ = os.RemoveAll(u.dir)
			if err := os.MkdirAll(u.dir, 0700); err != nil {
				return err
			}
			cmd := exec.Command(u.edgePath,
				fmt.Sprintf("--remote-debugging-port=%d", u.port),
				"--remote-allow-origins=*",
				"--user-data-dir="+u.dir,
				"--no-first-run",
				"about:blank")
			cmd.Stdout = nil
			cmd.Stderr = nil
			if err := cmd.Start(); err != nil {
				return err
			}
			u.cmd = cmd
			lastErr = u.launchAndDiscover(ctx, time.Now().Add(30*time.Second), false)
		}
	}
	if lastErr != nil {
		return lastErr
	}
	return nil
}

func (u *edgeUnlocker) launchAndDiscover(ctx context.Context, deadline time.Time, restart bool) error {
	if restart {
		if err := u.killStaleBrowserProcesses(); err != nil {
			return err
		}
		if err := os.MkdirAll(u.dir, 0700); err != nil {
			return err
		}
		cmd := exec.Command(u.edgePath,
			fmt.Sprintf("--remote-debugging-port=%d", u.port),
			"--remote-allow-origins=*",
			"--user-data-dir="+u.dir,
			"--window-position=-32000,-32000",
			"--window-size=1280,860",
			"--no-first-run",
			"--disable-background-timer-throttling",
			"about:blank")
		cmd.Stdout = nil
		cmd.Stderr = nil
		if err := cmd.Start(); err != nil {
			return err
		}
		u.cmd = cmd
	}
	for time.Now().Before(deadline) {
		select {
		case <-ctx.Done():
			u.shutdown()
			return ctx.Err()
		default:
		}
		host, path, err := u.discoverTarget()
		if err == nil {
			u.wsHost, u.wsPath = host, path
			u.lastUse = time.Now()
			return nil
		}
		time.Sleep(time.Second)
	}
	u.shutdown()
	return errors.New("Edge debug port unable to connect")
}

func (u *edgeUnlocker) discoverTarget() (string, string, error) {
	client := &http.Client{Timeout: 4 * time.Second}
	resp, err := client.Get(fmt.Sprintf("http://127.0.0.1:%d/json/list", u.port))
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	var targets []struct {
		Type                 string `json:"type"`
		WebSocketDebuggerURL string `json:"webSocketDebuggerUrl"`
	}
	if err := json.NewDecoder(resp.Body).Decode(&targets); err != nil {
		return "", "", err
	}
	for _, target := range targets {
		if target.Type != "page" || target.WebSocketDebuggerURL == "" {
			continue
		}
		parsed, err := url.Parse(target.WebSocketDebuggerURL)
		if err != nil {
			continue
		}
		return parsed.Host, parsed.Path, nil
	}
	return "", "", errors.New("no page target available")
}

func (u *edgeUnlocker) clearanceCookies(ctx context.Context, targetURL string) ([]string, error) {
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
			if parsed, perr := url.Parse(targetURL); perr == nil {
				storeSharedClearance(parsed.Hostname(), cookies)
			}
			return cookies, nil
		}
	}
	return nil, errors.New("Edge 未取得 CF 通行 Cookie")
}

func (u *edgeUnlocker) shutdown() {
	if u.cmd != nil && u.cmd.Process != nil {
		_ = u.cmd.Process.Kill()
	}
	u.cmd = nil
	u.wsHost = ""
	u.wsPath = ""
}

func (u *edgeUnlocker) fetchPage(ctx context.Context, targetURL string) (string, error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	if !u.available() {
		return "", errors.New("該站源需要 Windows Edge 瀏覽器解封")
	}
	if err := u.ensureBrowser(ctx); err != nil {
		return "", err
	}
	u.lastUse = time.Now()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		u.shutdown()
		if err2 := u.ensureBrowser(ctx); err2 != nil {
			return "", err2
		}
		u.lastUse = time.Now()
		if conn, err = dialCDP(u.wsHost, u.wsPath); err != nil {
			return "", err
		}
	}
	defer conn.close()
	if err := conn.call(ctx, "Page.enable", nil); err != nil {
		return "", err
	}
	if err := conn.call(ctx, "Network.enable", nil); err != nil {
		return "", err
	}
	origin := deriveOrigin(targetURL)
	cookies, cookieErr := conn.cookies(ctx, origin)
	if cookieErr == nil && !hasCFClearance(cookies) {
		if err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {
			return "", err
		}
		deadline := time.Now().Add(edgeUnlockMaxWait)
		for time.Now().Before(deadline) {
			select {
			case <-ctx.Done():
				return "", ctx.Err()
			default:
			}
			time.Sleep(edgeUnlockPollInterval)
			cookies, cookieErr = conn.cookies(ctx, origin)
			if cookieErr == nil && hasCFClearance(cookies) {
				if parsed, perr := url.Parse(targetURL); perr == nil {
					storeSharedClearance(parsed.Hostname(), cookies)
				}
				break
			}
		}
	}
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": targetURL}); err != nil {
		return "", err
	}
	var last string
	for attempt := 0; attempt < 3; attempt++ {
		deadline := time.Now().Add(edgePageMaxWait)
		last = ""
		for time.Now().Before(deadline) {
			select {
			case <-ctx.Done():
				return "", ctx.Err()
			default:
			}
			time.Sleep(edgePagePollInterval)
			raw, err := conn.evaluate(ctx, `JSON.stringify({href: location.href, html: document.documentElement.outerHTML})`)
			if err != nil {
				continue
			}
			var page struct {
				Href string `json:"href"`
				HTML string `json:"html"`
			}
			if json.Unmarshal([]byte(raw), &page) != nil {
				continue
			}
			last = page.HTML
			accept := u.accept
			if accept == nil {
				accept = edgePageAccepted
			}
			if accept(targetURL, page.Href, page.HTML) {
				return page.HTML, nil
			}
		}
		if attempt < 2 && (strings.Contains(last, "正在執行安全驗證") || strings.Contains(last, "Just a moment")) {
			if err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {
				return "", err
			}
			time.Sleep(8 * time.Second)
		}
		if err := conn.call(ctx, "Page.navigate", map[string]any{"url": targetURL}); err != nil {
			return "", err
		}
	}
	if last == "" {
		u.shutdown()
		if err := u.ensureBrowser(ctx); err != nil {
			return "", err
		}
		u.lastUse = time.Now()
		if conn2, err2 := dialCDP(u.wsHost, u.wsPath); err2 == nil {
			defer conn2.close()
			if err := conn2.call(ctx, "Page.navigate", map[string]any{"url": targetURL}); err == nil {
				deadline := time.Now().Add(edgePageMaxWait)
				for time.Now().Before(deadline) {
					select {
					case <-ctx.Done():
						return "", ctx.Err()
					default:
					}
					time.Sleep(edgePagePollInterval)
					raw, err := conn2.evaluate(ctx, `JSON.stringify({href: location.href, html: document.documentElement.outerHTML})`)
					if err != nil {
						continue
					}
					var page struct {
						Href string `json:"href"`
						HTML string `json:"html"`
					}
					if json.Unmarshal([]byte(raw), &page) != nil {
						continue
					}
					if page.HTML != "" {
						accept := u.accept
						if accept == nil {
							accept = edgePageAccepted
						}
						if accept(targetURL, page.Href, page.HTML) {
							return page.HTML, nil
						}
						last = page.HTML
					}

				}
			}
		}
	}
	if last != "" {
		return last, errors.New("頁面內容未在等待視窗內解析完成")
	}
	return "", errors.New("頁面內容未在等待視窗內解析完成")
}

func edgePageAcceptedOrGeneric(targetURL, href, html string) bool {
	if edgePageAccepted(targetURL, href, html) {
		return true
	}
	return AcceptGeneric(targetURL, href, html)
}

func edgePageAccepted(targetURL, href, html string) bool {
	if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") ||
		strings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") ||
		strings.Contains(html, "window._cf_chl_opt") || strings.Contains(html, "/cdn-cgi/challenge-platform") ||
		strings.Contains(html, "請完成安全驗證") {
		return false
	}
	targetPath := strings.TrimSuffix(targetURL, "/")
	hrefPath := strings.TrimSuffix(strings.SplitN(href, "?", 2)[0], "/")
	suffix := strings.TrimPrefix(targetPath, deriveOrigin(targetURL))
	if suffix == "" {
		return true
	}
	if strings.HasSuffix(strings.ToLower(hrefPath), strings.ToLower(suffix)) {
		return true
	}
	return strings.Contains(html, ".m3u8") || strings.Contains(html, "hlsUrl") ||
		strings.Contains(html, "videos_list_search_result") || strings.Contains(html, "vdownload.hembed.com")
}
func hasCFClearance(cookies []string) bool {
	for _, name := range cookies {
		if name == "cf_clearance" {
			return true
		}
	}
	return false
}

type cdpConn struct {
	conn   net.Conn
	buf    []byte
	nextID int
}

func dialCDP(host, path string) (*cdpConn, error) {
	conn, err := net.DialTimeout("tcp", host, 10*time.Second)
	if err != nil {
		return nil, err
	}
	if err := conn.SetReadDeadline(time.Now().Add(20 * time.Second)); err != nil {
		conn.Close()
		return nil, err
	}
	key := make([]byte, 16)
	if _, err := rand.Read(key); err != nil {
		conn.Close()
		return nil, err
	}
	request := fmt.Sprintf("GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n",
		path, host, base64.StdEncoding.EncodeToString(key))
	if _, err := conn.Write([]byte(request)); err != nil {
		conn.Close()
		return nil, err
	}
	buf := make([]byte, 0, 8192)
	marker := []byte("\r\n\r\n")
	for !containsBytes(buf, marker) && len(buf) < 65536 {
		chunk := make([]byte, 8192)
		n, err := conn.Read(chunk)
		if err != nil {
			conn.Close()
			return nil, err
		}
		buf = append(buf, chunk[:n]...)
	}
	if !containsBytes(buf, marker) || !strings.Contains(string(buf), " 101 ") {
		conn.Close()
		return nil, errors.New("websocket handshake rejected")
	}
	idx := indexBytes(buf, marker)
	return &cdpConn{conn: conn, buf: append([]byte(nil), buf[idx+len(marker):]...)}, nil
}

func containsBytes(buf, marker []byte) bool { return indexBytes(buf, marker) >= 0 }

func indexBytes(buf, marker []byte) int {
	for i := 0; i+len(marker) <= len(buf); i++ {
		if string(buf[i:i+len(marker)]) == string(marker) {
			return i
		}
	}
	return -1
}

func (c *cdpConn) close() { _ = c.conn.Close() }

func isCDPTimeoutErr(err error) bool {
	if errors.Is(err, os.ErrDeadlineExceeded) {
		return true
	}
	var netErr net.Error
	return errors.As(err, &netErr) && netErr.Timeout()
}


func (c *cdpConn) writeText(payload []byte) error {
	mask := make([]byte, 4)
	if _, err := rand.Read(mask); err != nil {
		return err
	}
	masked := make([]byte, len(payload))
	for i := range payload {
		masked[i] = payload[i] ^ mask[i%4]
	}
	var head []byte
	switch n := len(payload); {
	case n < 126:
		head = []byte{0x81, 0x80 | byte(n)}
	case n < 65536:
		head = []byte{0x81, 0x80 | 126, byte(n >> 8), byte(n)}
	default:
		head = []byte{0x81, 0x80 | 127, byte(n >> 56), byte(n >> 48), byte(n >> 40), byte(n >> 32), byte(n >> 24), byte(n >> 16), byte(n >> 8), byte(n)}
	}
	_, err := c.conn.Write(append(append(head, mask...), masked...))
	return err
}

func (c *cdpConn) fill(dst []byte) error {
	if err := c.conn.SetReadDeadline(time.Now().Add(6 * time.Second)); err != nil {
		return err
	}
	for len(c.buf) < len(dst) {
		chunk := make([]byte, 32768)
		n, err := c.conn.Read(chunk)
		if err != nil {
			return err
		}
		if n == 0 {
			return errors.New("connection closed")
		}
		c.buf = append(c.buf, chunk[:n]...)
	}
	copy(dst, c.buf[:len(dst)])
	c.buf = c.buf[len(dst):]
	return nil
}

func (c *cdpConn) readText() (string, error) {
	for {
		header := make([]byte, 2)
		if err := c.fill(header); err != nil {
			return "", err
		}
		opcode := header[0] & 0x0f
		length := int(header[1] & 0x7f)
		switch length {
		case 126:
			ext := make([]byte, 2)
			if err := c.fill(ext); err != nil {
				return "", err
			}
			length = int(binary.BigEndian.Uint16(ext))
		case 127:
			ext := make([]byte, 8)
			if err := c.fill(ext); err != nil {
				return "", err
			}
			length = int(binary.BigEndian.Uint64(ext))
		}
		payload := make([]byte, length)
		if err := c.fill(payload); err != nil {
			return "", err
		}
		switch opcode {
		case 0x1:
			return string(payload), nil
		case 0x8:
			return "", errors.New("CDP connection closed")
		}
	}
}

func (c *cdpConn) awaitID(ctx context.Context, id int) (map[string]any, error) {
	deadline := time.Now().Add(90 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case <-ctx.Done():
			return nil, ctx.Err()
		default:
		}
		text, err := c.readText()
		if err != nil {
			if isCDPTimeoutErr(err) {
				continue
			}
			return nil, err
		}
		var msg map[string]any
		if json.Unmarshal([]byte(text), &msg) != nil {
			continue
		}
		if got, ok := msg["id"].(float64); ok && int(got) == id {
			return msg, nil
		}
	}
	return nil, errors.New("CDP command timed out")
}

func (c *cdpConn) call(ctx context.Context, method string, params map[string]any) error {
	c.nextID++
	payload, err := json.Marshal(map[string]any{"id": c.nextID, "method": method, "params": params})
	if err != nil {
		return err
	}
	if err := c.writeText(payload); err != nil {
		return err
	}
	if _, err := c.awaitID(ctx, c.nextID); err != nil {
		return fmt.Errorf("CDP %s: %w", method, err)
	}
	return nil
}

func (c *cdpConn) evaluate(ctx context.Context, expression string) (string, error) {
	c.nextID++
	payload, err := json.Marshal(map[string]any{"id": c.nextID, "method": "Runtime.evaluate",
		"params": map[string]any{"expression": expression, "returnByValue": true, "awaitPromise": true}})
	if err != nil {
		return "", err
	}
	if err := c.writeText(payload); err != nil {
		return "", err
	}
	msg, err := c.awaitID(ctx, c.nextID)
	if err != nil {
		return "", err
	}
	result, _ := msg["result"].(map[string]any)
	inner, _ := result["result"].(map[string]any)
	value, ok := inner["value"].(string)
	if !ok {
		return "", errors.New("Runtime.evaluate returned no value")
	}
	return value, nil
}

func (c *cdpConn) cookies(ctx context.Context, target string) ([]string, error) {
	c.nextID++
	payload, err := json.Marshal(map[string]any{"id": c.nextID, "method": "Network.getCookies",
		"params": map[string]any{"urls": []string{target}}})
	if err != nil {
		return nil, err
	}
	if err := c.writeText(payload); err != nil {
		return nil, err
	}
	msg, err := c.awaitID(ctx, c.nextID)
	if err != nil {
		return nil, err
	}
	result, _ := msg["result"].(map[string]any)
	list, _ := result["cookies"].([]any)
	names := make([]string, 0, len(list))
	for _, item := range list {
		if cookie, ok := item.(map[string]any); ok {
			if name, ok := cookie["name"].(string); ok {
				names = append(names, name)
			}
		}
	}
	return names, nil
}

func (u *edgeUnlocker) killStaleBrowserProcesses() error {
	// Chrome delegates to an already-running instance when another process
	// shares the profile directory, so stale browsers holding our dir must
	// die before a fresh launch can claim the debug port.
	cmd := exec.Command("powershell", "-NoProfile", "-Command",
		"Get-CimInstance Win32_Process -Filter \"Name='chrome.exe' OR Name='msedge.exe'\" | Where-Object { $_.CommandLine -match '"+filepath.Base(u.dir)+"' } | ForEach-Object { Stop-Process -Id $_.ProcessId -Force }")
	hideConsoleWindow(cmd)
	out, err := cmd.Output()
	_ = out
	return err
}

func deriveOrigin(targetURL string) string {
	parsed, err := url.Parse(targetURL)
	if err != nil || parsed.Host == "" {
		return "https://18jav.tv/"
	}
	return parsed.Scheme + "://" + parsed.Host + "/"
}


