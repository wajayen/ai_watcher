package core

import (
	"bytes"
	"context"
	"crypto/subtle"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

type nativeLANFailure struct {
	code, message string
	cause         error
}

func (failure *nativeLANFailure) Error() string { return failure.message }
func (failure *nativeLANFailure) Unwrap() error { return failure.cause }
func nativeLANIdentityFailure(message string) error {
	return &nativeLANFailure{code: "lan_identity", message: message}
}

const nativeLANClockSkew = 15 * time.Minute

func nativeLANResponseFailure(status int, message string) *nativeLANFailure {
	code := "lan_rejected"
	switch status {
	case http.StatusUnauthorized:
		code = "lan_session"
	case http.StatusForbidden:
		code = "lan_identity"
	case http.StatusTooManyRequests, http.StatusServiceUnavailable:
		code = "lan_busy"
	case http.StatusGatewayTimeout:
		code = "lan_timeout"
	}
	return &nativeLANFailure{code: code, message: message}
}

func (link *nativeLANServer) request(parent context.Context, input nativeLANInput, probe bool) (any, error) {
	address, err := nativeLANAddress(input.Address)
	if err != nil {
		return nil, err
	}
	if !probe && (!nativeLANPin.MatchString(input.Pin) || !nativeLANID.MatchString(input.DeviceID)) {
		return nil, errors.New("目標設備證書無效")
	}
	if probe {
		input.Path = "hello"
	}
	if !nativeLANPath(input.Path) || len(input.Payload) > nativeLANLimit-16384 || !nativeLANID.MatchString(input.RequestID) {
		return nil, errors.New("設備請求無效")
	}
	timeout := 55 * time.Second
	if input.TimeoutMS > 0 {
		timeout = time.Duration(max(1000, min(input.TimeoutMS, 55000))) * time.Millisecond
	}
	ctx, cancel := context.WithTimeout(parent, timeout)
	defer cancel()
	link.mu.Lock()
	select {
	case <-link.done:
		link.mu.Unlock()
		return nil, errors.New("設備接收已關閉")
	default:
	}
	if len(link.requests) >= 8 || link.requests[input.RequestID] != nil {
		link.mu.Unlock()
		return nil, &nativeLANFailure{code: "lan_local_busy", message: "設備連接正忙，請稍后重試"}
	}
	link.requests[input.RequestID] = cancel
	var observedPin, observedID string
	transport := link.transportCache[address]
	if transport == nil {
		transport = &http.Transport{
			Proxy: nil, DialContext: (&net.Dialer{Timeout: 7 * time.Second}).DialContext,
			TLSHandshakeTimeout: 7 * time.Second, ResponseHeaderTimeout: 55 * time.Second,
			TLSClientConfig: &tls.Config{
				MinVersion: tls.VersionTLS13, Certificates: []tls.Certificate{link.cert},
				InsecureSkipVerify: true,
				VerifyConnection: func(state tls.ConnectionState) error {
					if len(state.PeerCertificates) == 0 {
						link.logIdentityFailure("對端無客戶端證書", "", "", time.Time{}, time.Time{}, 0)
						return nativeLANIdentityFailure("設備證書無效")
					}
					cert := state.PeerCertificates[0]
					if len(state.PeerCertificates) > 1 && input.Pin != "" {
						for _, candidate := range state.PeerCertificates {
							if subtle.ConstantTimeCompare([]byte(input.Pin), []byte(nativeLANFingerprint(candidate))) == 1 {
								cert = candidate
								break
							}
						}
					}
					observedPin, observedID = nativeLANFingerprint(cert), cert.Subject.CommonName
					now := time.Now()
					if !nativeLANID.MatchString(observedID) ||
						cert.CheckSignature(cert.SignatureAlgorithm, cert.RawTBSCertificate, cert.Signature) != nil {
						link.logIdentityFailure("對端設備證書驗證失敗", observedPin, observedID, cert.NotBefore, cert.NotAfter, len(state.PeerCertificates))
						link.logIdentityFailure("對端設備證書驗證失敗", observedPin, observedID, cert.NotBefore, cert.NotAfter, len(state.PeerCertificates))
						return nativeLANIdentityFailure("設備證書無效或已過期")
					}
					if input.Pin != "" && subtle.ConstantTimeCompare([]byte(input.Pin), []byte(observedPin)) == 1 {
						return nil
					}
					if now.Add(nativeLANClockSkew).Before(cert.NotBefore) || now.Add(-nativeLANClockSkew).After(cert.NotAfter) {
						return nativeLANIdentityFailure("設備證書無效或已過期")
					}
					if input.Pin != "" && subtle.ConstantTimeCompare([]byte(input.Pin), []byte(observedPin)) != 1 {
						return nativeLANIdentityFailure("設備證書已改變，請在設備列表中核對後重新配對")
					}
					if input.DeviceID != "" && input.DeviceID != observedID {
						return nativeLANIdentityFailure("設備身份与已記住的目標不一致")
					}
					return nil
				},
			},
		}
		link.transportCache[address] = transport
		link.transportLast[address] = time.Now();
	}
	now := time.Now()
	start := link.nextRequest
	if start.Before(now) {
		start = now
	}
	link.nextRequest = start.Add(50 * time.Millisecond)
	link.mu.Unlock()
	defer func() {
		link.mu.Lock()
		delete(link.requests, input.RequestID)
		link.mu.Unlock()
	}()
	if delay := time.Until(start); delay > 0 {
		timer := time.NewTimer(delay)
		defer timer.Stop()
		select {
		case <-timer.C:
		case <-ctx.Done():
			return nil, ctx.Err()
		case <-link.done:
			return nil, errors.New("設備接收已關閉")
		}
	}
	client := &http.Client{Transport: transport, CheckRedirect: func(*http.Request, []*http.Request) error {
		return errors.New("設備連接不接受重定向")
	}}
	body := input.Payload
	if len(body) == 0 {
		body = json.RawMessage("{}")
	}
	target := url.URL{Scheme: "https", Host: address, Path: "/zgj/v1/" + input.Path}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, target.String(), bytes.NewReader(body))
	if err != nil {
		return nil, err
	}
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("X-Zgj-Device", link.identity.ID)
	if !probe && input.Token != "" {
		request.Header.Set("Authorization", "Bearer "+input.Token)
	}
	response, err := client.Do(request)
	if err != nil {
		var identity *nativeLANFailure
		if errors.As(err, &identity) {
			link.mu.Lock()
			delete(link.transportCache, address)
			delete(link.transportLast, address)
			link.mu.Unlock()
			return nil, identity
		}
		code := "lan_network"
		if errors.Is(err, context.DeadlineExceeded) {
			code = "lan_timeout"
		}
		return nil, &nativeLANFailure{code: code, message: fmt.Sprintf("局域網連接失敗：%v", err), cause: err}
	}
	defer response.Body.Close()
	data, err := io.ReadAll(io.LimitReader(response.Body, nativeLANLimit+1))
	if err != nil || len(data) > nativeLANLimit {
		return nil, errors.New("对方返回的數據過大或傳輸中断")
	}
	var envelope struct {
		OK    bool            `json:"ok"`
		Error string          `json:"error"`
		Data  json.RawMessage `json:"data"`
	}
	if response.StatusCode != http.StatusOK {
		preview := strings.TrimSpace(string(data))
		if len(preview) > 200 {
			preview = preview[:200]
		}
		return nil, nativeLANResponseFailure(response.StatusCode, preview)
	}
	if json.Unmarshal(data, &envelope) != nil {
		if !probe && input.Token != "" {
			retryRequest, retryErr := http.NewRequestWithContext(ctx, http.MethodPost, target.String(), bytes.NewReader(body))
			if retryErr == nil {
				retryRequest.Header.Set("Content-Type", "application/json")
				retryRequest.Header.Set("X-Zgj-Device", link.identity.ID)
				retryResponse, retryDoErr := client.Do(retryRequest)
				if retryDoErr == nil {
					retryData, retryReadErr := io.ReadAll(io.LimitReader(retryResponse.Body, nativeLANLimit+1))
					retryResponse.Body.Close()
					if retryReadErr == nil && len(retryData) <= nativeLANLimit && json.Unmarshal(retryData, &envelope) == nil {
						if !envelope.OK {
							message := envelope.Error
							if message == "" || len(message) > 1000 {
								message = "对方未接受連接，請重新選擇設備"
							}
							return nil, nativeLANResponseFailure(retryResponse.StatusCode, message)
						}
					}
				}
			}
		}
		return nil, &nativeLANFailure{code: "lan_protocol", message: fmt.Sprintf("对方設備的協議版本不兼容（HTTP %d）", response.StatusCode)}
	}
	if !envelope.OK {
		message := envelope.Error
		if message == "" || len(message) > 1000 {
			message = "对方未接受連接，請重新選擇設備"
		}
		return nil, nativeLANResponseFailure(response.StatusCode, message)
	}
	if probe {
		var info map[string]any
		if json.Unmarshal(envelope.Data, &info) != nil || info["deviceId"] != observedID || info["pin"] != observedPin {
			return nil, nativeLANIdentityFailure("設備身份響應不一致")
		}
		info["address"] = address
		return info, nil
	}
	return envelope.Data, nil
}

func nativeLANPath(path string) bool {
	switch path {
	case "media/transfer/prepare", "media/transfer/status", "media/transfer/verify", "media/transfer/commit", "hello", "pair", "status", "media/catalog", "covers/fetch", "media/prepare", "media/release", "media/renew", "sync/summary", "sync/records", "sync/begin",
		"sync/chunk", "sync/commit", "sync/cancel", "sync/receipt",
		"play/prepare", "play/start", "play/status", "play/cancel":
		return true
	}
	return false
}

func nativeLANWrite(w http.ResponseWriter, status int, data any, err error) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	body := map[string]any{"ok": err == nil}
	if err != nil {
		body["error"] = err.Error()
	} else {
		body["data"] = data
	}
	_ = json.NewEncoder(w).Encode(body)
}

func (link *nativeLANServer) serve(w http.ResponseWriter, request *http.Request) {
	if strings.HasPrefix(request.URL.Path, "/zgj/media/") {
		link.serveMedia(w, request)
		return
	}
	host, _, err := net.SplitHostPort(request.RemoteAddr)
	if err != nil || !nativeLANPrivate(host) || request.Method != http.MethodPost ||
		request.URL.RawQuery != "" || request.Header.Get("Origin") != "" ||
		request.TLS == nil || len(request.TLS.PeerCertificates) != 1 {
		nativeLANWrite(w, http.StatusForbidden, nil, errors.New("不接受此設備請求"))
		return
	}
	path := strings.TrimPrefix(request.URL.Path, "/zgj/v1/")
	if !strings.HasPrefix(request.URL.Path, "/zgj/v1/") || !nativeLANPath(path) {
		nativeLANWrite(w, http.StatusNotFound, nil, errors.New("設備操作不存在"))
		return
	}
	cert := request.TLS.PeerCertificates[0]
	peerID, pin := cert.Subject.CommonName, nativeLANFingerprint(cert)
	if !nativeLANID.MatchString(peerID) || peerID == link.identity.ID ||
		request.Header.Get("X-Zgj-Device") != peerID ||
		time.Now().Add(nativeLANClockSkew).Before(cert.NotBefore) ||
					time.Now().Add(-nativeLANClockSkew).After(cert.NotAfter) ||
		cert.CheckSignature(cert.SignatureAlgorithm, cert.RawTBSCertificate, cert.Signature) != nil {
		nativeLANWrite(w, http.StatusForbidden, nil, errors.New("設備身份校驗失敗"))
		return
	}
	select {
	case link.slots <- struct{}{}:
		defer func() { <-link.slots }()
	default:
		nativeLANWrite(w, http.StatusTooManyRequests, nil, errors.New("設備正忙，請稍后重試"))
		return
	}
	link.mu.Lock()
	now := time.Now()
	for address, rate := range link.rates {
		if now.Sub(rate.start) > time.Minute {
			delete(link.rates, address)
		}
	}
	for address, last := range link.transportLast {
		if now.Sub(last) > 5*time.Minute {
			delete(link.transportLast, address)
			delete(link.transportCache, address)
		}
	}
	rate := link.rates[host]
	if now.Sub(rate.start) > time.Second {
		rate = nativeLANRate{start: now}
	}
	rate.count++
	if len(link.rates) >= 128 {
		if _, exists := link.rates[host]; !exists {
			var oldest time.Time
			var oldestAddress string
			for address, entry := range link.rates {
				if oldestAddress == "" || entry.start.Before(oldest) {
					oldestAddress, oldest = address, entry.start
				}
			}
			if oldestAddress != "" {
				delete(link.rates, oldestAddress)
			}
		}
	}
	link.rates[host] = rate
	allowed := path == "hello" || path == "pair" ||
		link.allowedID == peerID && link.allowedPin == pin && link.token != "" &&
			now.Sub(link.seen) < 2*time.Minute &&
			subtle.ConstantTimeCompare([]byte(request.Header.Get("Authorization")), []byte("Bearer "+link.token)) == 1
	if allowed && path != "hello" && path != "pair" {
		link.seen = now
	}
	link.mu.Unlock()
	if rate.count > 30 || len(request.Header.Get("Authorization")) > 128 {
		nativeLANWrite(w, http.StatusTooManyRequests, nil, errors.New("設備請求過于頻繁"))
		return
	}
	if !allowed {
		nativeLANWrite(w, http.StatusUnauthorized, nil, errors.New("連接或用戶會话已失效，請重新連接"))
		return
	}
	if path == "hello" {
		nativeLANWrite(w, http.StatusOK, link.info(false), nil)
		return
	}
	data, err := io.ReadAll(http.MaxBytesReader(w, request.Body, nativeLANLimit-16384))
	if err != nil || !json.Valid(data) {
		nativeLANWrite(w, http.StatusBadRequest, nil, errors.New("設備記錄格式或大小無效"))
		return
	}
	id, err := nativeLANRandom(16)
	if err != nil {
		nativeLANWrite(w, http.StatusInternalServerError, nil, err)
		return
	}
	reply := make(chan nativeLANReply, 1)
	link.mu.Lock()
	link.pending[id] = reply
	link.mu.Unlock()
	defer func() {
		link.mu.Lock()
		delete(link.pending, id)
		link.mu.Unlock()
	}()
	timer := time.NewTimer(55 * time.Second)
	defer timer.Stop()
	select {
	case link.events <- nativeLANEvent{id, path, peerID, pin, host, data}:
	case <-link.done:
		nativeLANWrite(w, http.StatusServiceUnavailable, nil, errors.New("設備接收已關閉"))
		return
	case <-request.Context().Done():
		nativeLANWrite(w, http.StatusServiceUnavailable, nil, errors.New("設備請求已中断"))
		return
	case <-timer.C:
		nativeLANWrite(w, http.StatusServiceUnavailable, nil, errors.New("对方應用未能及時處理請求"))
		return
	}
	select {
	case result := <-reply:
		if result.Error != "" {
			if len(result.Error) > 1000 {
				result.Error = "对方未能完成本次操作"
			}
			nativeLANWrite(w, http.StatusConflict, nil, errors.New(result.Error))
		} else {
			nativeLANWrite(w, http.StatusOK, result.Payload, nil)
		}
	case <-link.done:
		nativeLANWrite(w, http.StatusGatewayTimeout, nil, errors.New("設備接收已關閉"))
		return
	case <-request.Context().Done():
		nativeLANWrite(w, http.StatusGatewayTimeout, nil, errors.New("設備請求已中断"))
		return
	case <-timer.C:
		nativeLANWrite(w, http.StatusGatewayTimeout, nil, errors.New("对方應用響應超時，請保持前台並重試"))
	}
}
