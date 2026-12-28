package core

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
)

const nativeLANLimit = 768 << 10

var nativeLANID = regexp.MustCompile("^[a-f0-9]{32}$")
var nativeLANPin = regexp.MustCompile("^[a-f0-9]{64}$")

type nativeLANIdentity struct {
	ID          string `json:"id"`
	Certificate string `json:"certificate"`
	Key         string `json:"key"`
}

type nativeLANConfig struct {
	Name     string   `json:"name"`
	Kind     string   `json:"kind"`
	Account  string   `json:"account"`
	User     string   `json:"user"`
	Sources  []string `json:"sources"`
	AutoSync bool     `json:"autoSync"`
}

type nativeLANInput struct {
	MediaPort  int             `json:"mediaPort"`
	MediaFile  string          `json:"mediaFile"`
	TimeoutMS  int             `json:"timeoutMs"`
	Generation string          `json:"generation"`
	Config     nativeLANConfig `json:"config"`
	DeviceID   string          `json:"deviceId"`
	Pin        string          `json:"pin"`
	Address    string          `json:"address"`
	Token      string          `json:"token"`
	Path       string          `json:"path"`
	RequestID  string          `json:"requestId"`
	EventID    string          `json:"eventId"`
	Payload    json.RawMessage `json:"payload"`
	Drama      nativeDrama     `json:"drama"`
	CoverData  string          `json:"coverData"`
	Error      string          `json:"error"`
}

type nativeLANEvent struct {
	ID      string          `json:"id"`
	Path    string          `json:"path"`
	PeerID  string          `json:"peerId"`
	Pin     string          `json:"pin"`
	Host    string          `json:"host"`
	Payload json.RawMessage `json:"payload"`
}

type nativeLANReply struct {
	Payload json.RawMessage
	Error   string
}

type nativeLANRate struct {
	start time.Time
	count int
}

type nativeLANServer struct {
		diagnostics        *diagnosticLog
	mediaActive       int
	mediaLastActivity time.Time
	mediaShares       map[string]nativeMediaShare
	mediaGateways     map[string]*nativeMediaGateway
	mediaInboundSlots chan struct{}
	mediaLocalSlots   chan struct{}
	mu                sync.Mutex
	identity          nativeLANIdentity
	cert              tls.Certificate
	pin               string
	generation        string
	config            nativeLANConfig
	server            *http.Server
	listener          net.Listener
	events            chan nativeLANEvent
	pending           map[string]chan nativeLANReply
	requests          map[string]context.CancelFunc
	transportCache    map[string]*http.Transport
	transportLast   map[string]time.Time
	nextRequest       time.Time
	rates             map[string]nativeLANRate
	allowedID         string
	allowedPin        string
	token             string
	seen              time.Time
	done              chan struct{}
	closeOnce         sync.Once
	slots             chan struct{}
}

func nativeLANRandom(size int) (string, error) {
	value := make([]byte, size)
	if _, err := rand.Read(value); err != nil {
		return "", errors.New("無法創建設備連接身份")
	}
	return hex.EncodeToString(value), nil
}

func nativeLANCertificate(directory string) (nativeLANIdentity, tls.Certificate, error) {
	var identity nativeLANIdentity
	file := filepath.Join(directory, "lan-identity.json")
	data, err := os.ReadFile(file)
	if err == nil {
		if len(data) > 32768 || json.Unmarshal(data, &identity) != nil || !nativeLANID.MatchString(identity.ID) {
			return identity, tls.Certificate{}, errors.New("設備互聯身份損壞，原身份文件已保留")
		}
		cert, loadErr := tls.X509KeyPair([]byte(identity.Certificate), []byte(identity.Key))
		if loadErr != nil {
			return identity, cert, errors.New("無法讀取設備互聯證書")
		}
		return identity, cert, nil
	}
	if !os.IsNotExist(err) {
		return identity, tls.Certificate{}, err
	}
	id, err := nativeLANRandom(16)
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	template := &x509.Certificate{
		SerialNumber: serial, Subject: pkix.Name{CommonName: id},
		NotBefore: time.Now().Add(-24 * time.Hour), NotAfter: time.Now().AddDate(10, 0, 0),
		KeyUsage:              x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
		BasicConstraintsValid: true, DNSNames: []string{id + ".local"},
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	keyDER, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	identity = nativeLANIdentity{
		ID:          id,
		Certificate: string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der})),
		Key:         string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: keyDER})),
	}
	data, err = json.Marshal(identity)
	if err == nil {
		err = writeNativeCacheFile(file, data)
	}
	if err != nil {
		return identity, tls.Certificate{}, err
	}
	cert, err := tls.X509KeyPair([]byte(identity.Certificate), []byte(identity.Key))
	return identity, cert, err
}

func nativeLANPrivate(host string) bool {
	host, _, _ = strings.Cut(strings.Trim(host, "[]"), "%")
	ip := net.ParseIP(host)
	if ip == nil {
		return false
	}
	if ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLoopback() {
		return true
	}
	if b := ip.To4(); b != nil && b[0] == 100 && b[1] >= 64 && b[1] <= 127 {
		return true
	}
	return false
}

func nativeLANFallbackAddress(port int) string {
	interfaces, err := net.Interfaces()
	if err != nil {
		return ""
	}
	for _, iface := range interfaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			_, network, err := net.ParseCIDR(addr.String())
			if err != nil {
				continue
			}
			host := network.IP
			if host.To4() == nil || !nativeLANPrivate(host.String()) {
				continue
			}
			return net.JoinHostPort(host.String(), strconv.Itoa(port))
		}
	}
	return ""
}

func nativeLANAddress(address string) (string, error) {
	host, port, err := net.SplitHostPort(address)
	number, parseErr := strconv.Atoi(port)
	if err != nil || parseErr != nil || number < 1 || number > 65535 || !nativeLANPrivate(host) {
		return "", errors.New("請輸入局域網 IP 与端口，例如 192.168.1.8:53120")
	}
	return net.JoinHostPort(host, port), nil
}

func nativeLANFingerprint(cert *x509.Certificate) string {
	sum := sha256.Sum256(cert.Raw)
	return hex.EncodeToString(sum[:])
}

func nativeLANValidateConfig(config nativeLANConfig) error {
	if strings.TrimSpace(config.Name) == "" {
		return errors.New("設備名稱不能为空")
	}
	if len(config.Name) > 240 {
		return errors.New("設備名稱過長，最多 240 字")
	}
	if len(config.User) > 240 {
		return errors.New("用戶名過長，最多 240 字")
	}
	if !nativeLANID.MatchString(config.Account) {
		return errors.New("帳號必须是 32 位十六进制字符")
	}
	if len(config.Sources) > 128 {
		return errors.New("同步站源過多，最多 128 個")
	}
	switch config.Kind {
	case "phone", "computer", "tv":
	default:
		return errors.New("設備類型無效，請選擇手機、電腦或電視")
	}
	seen := map[string]bool{}
	for _, source := range config.Sources {
		if !nativeSourceAvailable(source) {
			continue
		}
		if seen[source] {
			return errNativeBuildSource
		}
		seen[source] = true
	}
	return nil
}

func newNativeLANServer(directory string, config nativeLANConfig, diag *diagnosticLog) (*nativeLANServer, error) {
	if err := nativeLANValidateConfig(config); err != nil {
		return nil, err
	}
	identity, cert, err := nativeLANCertificate(directory)
	if err != nil {
		return nil, err
	}
	leaf, err := x509.ParseCertificate(cert.Certificate[0])
	if err != nil {
		return nil, err
	}
	if leaf.Subject.CommonName != identity.ID || time.Now().Add(nativeLANClockSkew).Before(leaf.NotBefore) ||
		time.Now().Add(-nativeLANClockSkew).After(leaf.NotAfter) ||
		leaf.CheckSignature(leaf.SignatureAlgorithm, leaf.RawTBSCertificate, leaf.Signature) != nil {
		if diag != nil {
			_ = diag.write(diagnosticEvent{Level: "error", Event: "lan_identity", Source: "lan", Message: "自身設備互聯證書失效 cn=" + leaf.Subject.CommonName + " notBefore=" + leaf.NotBefore.Format(time.RFC3339) + " notAfter=" + leaf.NotAfter.Format(time.RFC3339)})
		}
		return nil, errors.New("設備互聯證書失效，原身份文件已保留")
	}
	generation, err := nativeLANRandom(16)
	if err != nil {
		return nil, err
	}
	listener, err := net.Listen("tcp", ":53120")
	if err != nil {
		listener, err = net.Listen("tcp", ":0")
	}
	if err != nil {
		return nil, errors.New("無法打開局域網接收端口")
	}
	link := &nativeLANServer{
		mediaShares: map[string]nativeMediaShare{}, mediaGateways: map[string]*nativeMediaGateway{},
		mediaInboundSlots: make(chan struct{}, 4), mediaLocalSlots: make(chan struct{}, 8),
		identity: identity, cert: cert, pin: nativeLANFingerprint(leaf), generation: generation, config: config, diagnostics: diag,
		listener: listener, events: make(chan nativeLANEvent, 16), pending: map[string]chan nativeLANReply{},
		requests: map[string]context.CancelFunc{}, transportCache: map[string]*http.Transport{},
		transportLast: map[string]time.Time{},
		rates: map[string]nativeLANRate{}, done: make(chan struct{}),
		slots: make(chan struct{}, 16),
	}
	link.server = &http.Server{
		Handler:           http.HandlerFunc(link.serve),
		ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 65 * time.Second,
		IdleTimeout: 30 * time.Second, MaxHeaderBytes: 8192, ErrorLog: log.New(io.Discard, "", 0),
		TLSConfig: &tls.Config{
			MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{cert},
			ClientAuth: tls.RequireAnyClientCert,
		},
	}
	go func() { _ = link.server.Serve(tls.NewListener(listener, link.server.TLSConfig)) }()
	return link, nil
}


func (link *nativeLANServer) logIdentityFailure(message, pin, id string, notBefore, notAfter time.Time, certs int) {
	if link.diagnostics == nil {
		return
	}
	_ = link.diagnostics.write(diagnosticEvent{
		Level: "error", Event: "lan_identity", Source: "lan",
		Message: message + " pin=" + pin + " cn=" + id + " notBefore=" + notBefore.Format(time.RFC3339) + " notAfter=" + notAfter.Format(time.RFC3339) + " certs=" + strconv.Itoa(certs),
	})
}
func (link *nativeLANServer) close() {
	link.closeOnce.Do(func() {
		close(link.done)
		link.closeMedia()
		for _, transport := range link.transportCache {
			transport.CloseIdleConnections()
		}
		_ = link.server.Close()
		link.mu.Lock()
		for _, cancel := range link.requests {
			cancel()
		}
		link.pending = map[string]chan nativeLANReply{}
		link.token, link.allowedID, link.allowedPin = "", "", ""
		link.mu.Unlock()
	})
}

func (link *nativeLANServer) info(private bool) map[string]any {
	link.mu.Lock()
	defer link.mu.Unlock()
	addresses := []string{}
	interfaces, _ := net.Interfaces()
	port := link.listener.Addr().(*net.TCPAddr).Port
	for _, network := range interfaces {
		if network.Flags&net.FlagUp == 0 || network.Flags&net.FlagLoopback != 0 {
			continue
		}
		rows, _ := network.Addrs()
		for _, row := range rows {
			host, _, err := net.ParseCIDR(row.String())
			if err != nil || !nativeLANPrivate(host.String()) || host.IsLoopback() {
				continue
			}
			text := host.String()
			if host.IsLinkLocalUnicast() && host.To4() == nil {
				text += "%" + network.Name
			}
			addresses = append(addresses, net.JoinHostPort(text, strconv.Itoa(port)))
		}
	}
	if len(addresses) == 0 {
		if fallback := nativeLANFallbackAddress(port); fallback != "" {
			addresses = append(addresses, fallback)
		}
	}
	result := map[string]any{
		"deviceId": link.identity.ID, "name": link.config.Name, "kind": link.config.Kind,
		"pin": link.pin, "port": port, "protocol": 1,
	}
	if private {
		result["generation"], result["addresses"] = link.generation, addresses
		result["account"], result["user"] = link.config.Account, link.config.User
		result["sources"], result["autoSync"] = link.config.Sources, link.config.AutoSync
	}
	return result
}

func (engine *nativeEngine) nativeLAN(ctx context.Context, command string, raw json.RawMessage) (any, error) {
	var input nativeLANInput
	if len(raw) > nativeLANLimit || json.Unmarshal(raw, &input) != nil {
		return nil, errors.New("設備連接請求無效")
	}
	engine.lanMu.Lock()
	if command == "stop" {
		if engine.lan != nil && (input.Generation == "" || input.Generation == engine.lan.generation) {
			engine.lan.close()
			engine.lan = nil
		}
		engine.lanMu.Unlock()
		return true, nil
	}
	if command == "start" {
		if engine.lan != nil {
			engine.lan.close()
			engine.lan = nil
		}
		var diag *diagnosticLog
		if engine.downloader != nil {
			diag = engine.downloader.diagnostics
		}
		link, err := newNativeLANServer(engine.directory, input.Config, diag)
		engine.lan = link
		engine.lanMu.Unlock()
		if err != nil {
			return nil, err
		}
		return link.info(true), nil
	}
	link := engine.lan
	engine.lanMu.Unlock()
	if link == nil || input.Generation != link.generation {
		if command == "networkState" || command == "networkChanged" {
			return map[string]any{"alive": false}, nil
		}
		if command == "mediaClose" || command == "mediaUnpublish" {
			return true, nil
		}
		return nil, errors.New("設備連接已失效，請重新連接")
	}
	switch command {
	case "coverSyncFetch":
		got, err := engine.covers.coverSyncFetch(ctx, input.Drama)
		return got, err
	case "coverSyncInstall":
		data, decodeErr := base64.StdEncoding.DecodeString(input.CoverData)
		if decodeErr != nil {
			return nil, errors.New("海報資料解析失敗")
		}
		got, err := engine.covers.coverSyncInstall(input.Drama, data)
		return got, err
	case "networkState", "networkChanged":
		return link.networkInfo(command == "networkChanged"), nil
	case "mediaPublish", "mediaUnpublish", "mediaOpen", "mediaClose":
		return link.mediaCommand(command, input)
	case "configure":
		if err := nativeLANValidateConfig(input.Config); err != nil {
			return nil, err
		}
		link.mu.Lock()
		if input.Config.Account != link.config.Account {
			link.mu.Unlock()
			return nil, errors.New("當前用戶已變更，請重新連接")
		}
		link.config = input.Config
		link.mu.Unlock()
		return true, nil
	case "allow":
		if !nativeLANID.MatchString(input.DeviceID) || !nativeLANPin.MatchString(input.Pin) || input.DeviceID == link.identity.ID {
			return nil, errors.New("目標設備身份無效")
		}
		link.mu.Lock()
		defer link.mu.Unlock()
		if link.allowedID != input.DeviceID || link.allowedPin != input.Pin || link.token == "" {
			token, err := nativeLANRandom(32)
			if err != nil {
				return nil, err
			}
			link.allowedID, link.allowedPin, link.token = input.DeviceID, input.Pin, token
		}
		link.seen = time.Now()
		return map[string]string{"token": link.token}, nil
	case "disconnect":
		link.mu.Lock()
		link.token, link.allowedID, link.allowedPin = "", "", ""
		for _, cancel := range link.requests {
			cancel()
		}
		link.mu.Unlock()
		link.closeMedia()
		return true, nil
	case "poll":
		timer := time.NewTimer(12 * time.Second)
		defer timer.Stop()
		select {
		case event := <-link.events:
			return map[string]any{"event": event}, nil
		case <-link.done:
			return nil, errors.New("設備接收已關閉")
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-timer.C:
			return map[string]any{}, nil
		}
	case "respond":
		link.mu.Lock()
		reply := link.pending[input.EventID]
		delete(link.pending, input.EventID)
		link.mu.Unlock()
		if reply == nil {
			return map[string]bool{"accepted": false}, nil
		}
		select {
		case reply <- nativeLANReply{input.Payload, input.Error}:
			return map[string]bool{"accepted": true}, nil
		default:
			return nil, errors.New("連接請求已結束")
		}
	case "cancel":
		link.mu.Lock()
		if cancel := link.requests[input.RequestID]; cancel != nil {
			cancel()
		}
		link.mu.Unlock()
		return true, nil
	case "request", "probe":
		return link.request(ctx, input, command == "probe")
	default:
		return nil, errors.New("設備互聯操作無效")
	}
}

func (link *nativeLANServer) networkInfo(changed bool) map[string]any {
	result := link.info(true)
	link.mu.Lock()
	result["alive"] = true
	result["mediaActive"] = link.mediaActive > 0 || !link.mediaLastActivity.IsZero() && time.Since(link.mediaLastActivity) < 10*time.Second
	var gateways []*nativeMediaGateway
	if changed {
		for _, gateway := range link.mediaGateways {
			gateways = append(gateways, gateway)
		}
	}
	link.mu.Unlock()
	for _, gateway := range gateways {
		gateway.transport.CloseIdleConnections()
	}
	return result
}
