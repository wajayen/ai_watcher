package core

import (
	"context"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"time"
)

func TestIsTLSResetFailureMatchesResetAliases(t *testing.T) {
	for _, text := range []string{
		"read tcp 1.2.3.4:443: connection reset by peer",
		"tls: handshake failure",
		"unexpected EOF",
		"write tcp: broken pipe",
		"recv tcp: EOF",
	} {
		if !isTLSResetFailure(errors.New(text)) {
			t.Errorf("未識別重置錯誤：%s", text)
		}
	}
	if isTLSResetFailure(errors.New("HTTP 403 Forbidden")) || isTLSResetFailure(nil) {
		t.Error("非重置錯誤被誤判為可備援")
	}
}

func TestAdultTLSFallbackSourceCoversAdultSources(t *testing.T) {
	for _, source := range []string{source18JAV, sourceMissav, sourceJable, sourceHanime1, sourceSupjav, sourceHayav, sourceAVBebe, sourceGetav, sourceJavdock, sourceTktube} {
		if !adultTLSFallbackSource(source) {
			t.Errorf("%s 缺少 TLS 重置備援", source)
		}
	}
	if adultTLSFallbackSource(sourceHongguo) || adultTLSFallbackSource("") {
		t.Error("非成人站源被誤判為可重置備援")
	}
}

func TestDoPreparedCatalogRequestRetriesAdultResetOverHTTP11(t *testing.T) {
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer server.Close()

	defaultDialer := &net.Dialer{Timeout: 10 * time.Second}
	base := server.Client().Transport.(*http.Transport).Clone()
	base.TLSClientConfig.InsecureSkipVerify = true
	var dialCalls int32
	base.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if atomic.AddInt32(&dialCalls, 1) == 1 {
			return nil, errors.New("read tcp: connection reset by peer (10054)")
		}
		return defaultDialer.DialContext(ctx, network, server.Listener.Addr().String())
	}

	downloader := &Downloader{
		client:  &http.Client{Transport: base, Timeout: 30 * time.Second},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	request, err := http.NewRequest(http.MethodGet, "https://cdn.missav.ws/seg0001.ts", nil)
	if err != nil {
		t.Fatal(err)
	}
	request.Host = server.Listener.Addr().String()

	response, err := downloader.doPreparedCatalogRequest(request, 0, nil)
	if err != nil {
		t.Fatalf("HTTP/1.1 重置備援失敗：%v", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("備援回應狀態碼 %d", response.StatusCode)
	}
	if got := atomic.LoadInt32(&dialCalls); got != 2 {
		t.Fatalf("重置後未走備援重試，撥號次數 %d", got)
	}
}
