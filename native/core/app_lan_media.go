package core

import (
	"context"
	"crypto/subtle"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

type nativeMediaShare struct {
	port          int
	deviceID, pin string
}
type nativeMediaGateway struct {
	id, token, entry, address, deviceID, pin string
	listener                                 net.Listener
	server                                   *http.Server
	transport                                *http.Transport
	ctx                                      context.Context
	cancel                                   context.CancelFunc
}

func (gateway *nativeMediaGateway) close() {
	gateway.cancel()
	_ = gateway.server.Close()
	gateway.transport.CloseIdleConnections()
}
func (gateway *nativeMediaGateway) playbackURL() string {
	return (&url.URL{Scheme: "http", Host: gateway.listener.Addr().String(), Path: "/" + gateway.id + "/" + gateway.entry}).String()
}

var nativeMediaSegment = regexp.MustCompile(`^[a-zA-Z0-9._-]+$`)

func nativeMediaPath(path string) bool {
	if len(path) == 0 || len(path) > 1024 {
		return false
	}
	for _, part := range strings.Split(path, "/") {
		if part == "." || part == ".." || !nativeMediaSegment.MatchString(part) {
			return false
		}
	}
	return true
}
func nativeMediaTransport() *http.Transport {
	return &http.Transport{Proxy: nil, DialContext: nativeMediaDial,
		TLSHandshakeTimeout: 5 * time.Second, ResponseHeaderTimeout: 8 * time.Second,
		DisableCompression: true, MaxIdleConnsPerHost: 4, IdleConnTimeout: 30 * time.Second}
}
func (link *nativeLANServer) mediaCommand(command string, input nativeLANInput) (any, error) {
	if !nativeLANID.MatchString(input.Token) {
		return nil, errors.New("影片租約無效")
	}
	link.mu.Lock()
	if command == "mediaUnpublish" {
		delete(link.mediaShares, input.Token)
		link.mu.Unlock()
		return true, nil
	}
	if command == "mediaClose" {
		gateway := link.mediaGateways[input.Token]
		delete(link.mediaGateways, input.Token)
		link.mu.Unlock()
		if gateway != nil {
			gateway.close()
		}
		return true, nil
	}
	select {
	case <-link.done:
		link.mu.Unlock()
		return nil, errors.New("區網服務已關閉")
	default:
	}
	if link.allowedID == "" || link.allowedPin == "" {
		link.mu.Unlock()
		return nil, errors.New("請先配對裝置")
	}
	if command == "mediaPublish" {
		if input.MediaPort < 1 || input.MediaPort > 65535 || len(link.mediaShares) >= 8 {
			link.mu.Unlock()
			return nil, errors.New("影片分享端口無效或已達上限")
		}
		link.mediaShares[input.Token] = nativeMediaShare{input.MediaPort, link.allowedID, link.allowedPin}
		link.mu.Unlock()
		return true, nil
	}
	if command != "mediaOpen" || input.DeviceID != link.allowedID || input.Pin != link.allowedPin ||
		!nativeMediaPath(input.MediaFile) || strings.Contains(input.MediaFile, "/") {
		link.mu.Unlock()
		return nil, errors.New("加密影片連線無效")
	}
	if existing := link.mediaGateways[input.Token]; existing != nil {
		result := map[string]any{"url": existing.playbackURL()}
		link.mu.Unlock()
		return result, nil
	}
	if len(link.mediaGateways) >= 8 {
		link.mu.Unlock()
		return nil, errors.New("影片工作已達上限")
	}
	link.mu.Unlock()
	address, err := nativeLANAddress(input.Address)
	if err != nil {
		return nil, err
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, err
	}
	id, err := nativeLANRandom(16)
	if err != nil {
		_ = listener.Close()
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	transport := nativeMediaTransport()
	transport.TLSClientConfig = &tls.Config{MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{link.cert},
		InsecureSkipVerify: true, VerifyConnection: func(state tls.ConnectionState) error {
			if len(state.PeerCertificates) != 1 {
				return nativeLANIdentityFailure("影片服務憑證無效")
			}
			cert := state.PeerCertificates[0]
			if cert.Subject.CommonName != input.DeviceID || time.Now().Add(nativeLANClockSkew).Before(cert.NotBefore) ||
				time.Now().Add(-nativeLANClockSkew).After(cert.NotAfter) ||
				cert.CheckSignature(cert.SignatureAlgorithm, cert.RawTBSCertificate, cert.Signature) != nil ||
				subtle.ConstantTimeCompare([]byte(nativeLANFingerprint(cert)), []byte(input.Pin)) != 1 {
				return nativeLANIdentityFailure("影片服務憑證與配對裝置不一致")
			}
			return nil
		}}
	gateway := &nativeMediaGateway{id: id, token: input.Token, entry: input.MediaFile, address: address,
		deviceID: input.DeviceID, pin: input.Pin, listener: listener, transport: transport, ctx: ctx, cancel: cancel}
	gateway.server = &http.Server{ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			host, _, err := net.SplitHostPort(r.RemoteAddr)
			ip := net.ParseIP(host)
			prefix := "/" + gateway.id + "/"
			if err != nil || ip == nil || !ip.IsLoopback() || !strings.HasPrefix(r.URL.Path, prefix) ||
				r.URL.RawQuery != "" || r.Header.Get("Origin") != "" || (r.Method != "GET" && r.Method != "HEAD") {
				http.Error(w, "不接受此影片請求", http.StatusForbidden)
				return
			}
			path := strings.TrimPrefix(r.URL.Path, prefix)
			if !nativeMediaPath(path) {
				http.NotFound(w, r)
				return
			}
			select {
			case link.mediaLocalSlots <- struct{}{}:
				defer func() { <-link.mediaLocalSlots }()
			default:
				http.Error(w, "影片服務忙碌", http.StatusServiceUnavailable)
				return
			}
			requestCtx, stop := context.WithCancel(r.Context())
			stopped := context.AfterFunc(gateway.ctx, stop)
			defer stopped()
			defer stop()
			target := &url.URL{Scheme: "https", Host: gateway.address, Path: "/zgj/media/" + gateway.token + "/" + path}
			link.forwardMedia(w, r.WithContext(requestCtx), target, gateway.transport, link.identity.ID)
		})}
	link.mu.Lock()
	select {
	case <-link.done:
		link.mu.Unlock()
		gateway.close()
		_ = listener.Close()
		return nil, errors.New("區網服務已關閉")
	default:
	}
	if link.allowedID != input.DeviceID || link.allowedPin != input.Pin || len(link.mediaGateways) >= 8 {
		link.mu.Unlock()
		gateway.close()
		_ = listener.Close()
		return nil, errors.New("裝置連線已變更")
	}
	if previous := link.mediaGateways[input.Token]; previous != nil {
		result := map[string]any{"url": previous.playbackURL()}
		link.mu.Unlock()
		gateway.close()
		_ = listener.Close()
		return result, nil
	}
	link.mediaGateways[input.Token] = gateway
	link.mu.Unlock()
	go func() { _ = gateway.server.Serve(listener) }()
	return map[string]any{"url": gateway.playbackURL()}, nil
}
func (link *nativeLANServer) closeMedia() {
	link.mu.Lock()
	gateways := link.mediaGateways
	link.mediaGateways = map[string]*nativeMediaGateway{}
	link.mediaShares = map[string]nativeMediaShare{}
	link.mu.Unlock()
	for _, gateway := range gateways {
		gateway.close()
	}
}
func (link *nativeLANServer) serveMedia(w http.ResponseWriter, r *http.Request) {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	parts := strings.Split(strings.TrimPrefix(r.URL.Path, "/zgj/media/"), "/")
	if err != nil || !nativeLANPrivate(host) || (r.Method != "GET" && r.Method != "HEAD") ||
		r.URL.RawQuery != "" || r.Header.Get("Origin") != "" || r.TLS == nil || len(r.TLS.PeerCertificates) != 1 ||
		len(parts) < 2 || !nativeLANID.MatchString(parts[0]) || !nativeMediaPath(strings.Join(parts[1:], "/")) {
		http.Error(w, "不接受此影片請求", http.StatusForbidden)
		return
	}
	cert := r.TLS.PeerCertificates[0]
	peer, pin := cert.Subject.CommonName, nativeLANFingerprint(cert)
	link.mu.Lock()
	share, exists := link.mediaShares[parts[0]]
	allowed := exists && peer == share.deviceID && peer == link.allowedID && r.Header.Get("X-Zgj-Device") == peer &&
		subtle.ConstantTimeCompare([]byte(pin), []byte(share.pin)) == 1 && pin == link.allowedPin
	link.mu.Unlock()
	if !allowed || time.Now().Add(nativeLANClockSkew).Before(cert.NotBefore) ||
		time.Now().Add(-nativeLANClockSkew).After(cert.NotAfter) ||
		cert.CheckSignature(cert.SignatureAlgorithm, cert.RawTBSCertificate, cert.Signature) != nil {
		http.Error(w, "影片租約或裝置身分無效", http.StatusForbidden)
		return
	}
	select {
	case link.mediaInboundSlots <- struct{}{}:
		defer func() { <-link.mediaInboundSlots }()
	default:
		http.Error(w, "影片服務忙碌", http.StatusServiceUnavailable)
		return
	}
	transport := nativeMediaTransport()
	defer transport.CloseIdleConnections()
	target := &url.URL{Scheme: "http", Host: net.JoinHostPort("127.0.0.1", nativeMediaPort(share.port)), Path: "/" + strings.Join(parts, "/")}
	link.forwardMedia(w, r, target, transport, "")
}
func nativeMediaPort(port int) string { return strconv.Itoa(port) }

type nativeMediaWriter struct {
	writer     http.ResponseWriter
	controller *http.ResponseController
}

func (writer nativeMediaWriter) Write(data []byte) (int, error) {
	_ = writer.controller.SetWriteDeadline(time.Now().Add(15 * time.Second))
	return writer.writer.Write(data)
}
func (link *nativeLANServer) forwardMedia(w http.ResponseWriter, r *http.Request, target *url.URL, transport *http.Transport, deviceID string) {
	request, err := http.NewRequestWithContext(r.Context(), r.Method, target.String(), nil)
	if err != nil {
		http.Error(w, "影片連線無效", http.StatusBadGateway)
		return
	}
	for _, key := range []string{"Range", "If-Range"} {
		if value := r.Header.Get(key); value != "" {
			request.Header.Set(key, value)
		}
	}
	if deviceID != "" {
		request.Header.Set("X-Zgj-Device", deviceID)
	}
	link.mu.Lock()
	link.mediaActive++
	link.mediaLastActivity = time.Now()
	link.mu.Unlock()
	defer func() { link.mu.Lock(); link.mediaActive--; link.mediaLastActivity = time.Now(); link.mu.Unlock() }()
	response, err := transport.RoundTrip(request)
	if err != nil {
		http.Error(w, "加密影片服務暫時無法回應", http.StatusBadGateway)
		return
	}
	defer response.Body.Close()
	if response.StatusCode >= 300 && response.StatusCode < 400 {
		http.Error(w, "影片服務不允許重新導向", http.StatusBadGateway)
		return
	}
	for _, key := range []string{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified", "Retry-After"} {
		if value := response.Header.Get(key); value != "" {
			w.Header().Set(key, value)
		}
	}
	w.Header().Set("Cache-Control", "no-store")
	controller := http.NewResponseController(w)
	_ = controller.SetWriteDeadline(time.Now().Add(15 * time.Second))
	w.WriteHeader(response.StatusCode)
	if r.Method != "HEAD" {
		_, _ = io.CopyBuffer(nativeMediaWriter{w, controller}, response.Body, make([]byte, 64*1024))
	}
}

type nativeMediaIdleConn struct {
	net.Conn
	timeout time.Duration
}

func (connection nativeMediaIdleConn) Read(buffer []byte) (int, error) {
	if err := connection.Conn.SetReadDeadline(time.Now().Add(connection.timeout)); err != nil {
		return 0, err
	}
	return connection.Conn.Read(buffer)
}
func nativeMediaDial(ctx context.Context, network, address string) (net.Conn, error) {
	connection, err := (&net.Dialer{Timeout: 5 * time.Second, KeepAlive: 20 * time.Second}).DialContext(ctx, network, address)
	if err != nil {
		return nil, err
	}
	return nativeMediaIdleConn{Conn: connection, timeout: 15 * time.Second}, nil
}
