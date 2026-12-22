package core

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

type alpnRetryTransport struct {
	failed bool
	hosts  *[]string
	body   string
}

func (t *alpnRetryTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	*t.hosts = append(*t.hosts, req.URL.Host)
	if !t.failed {
		t.failed = true
		return nil, errors.New("remote error: tls: no application protocol")
	}
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(t.body)), Request: req}, nil
}

func TestDoPreparedCatalogRequestRetriesAfterAlpnAlert(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer server.Close()
	var hosts []string
	transport := &alpnRetryTransport{hosts: &hosts, body: `{"ok":true}`}
	d := &Downloader{
		client:  &http.Client{Transport: transport},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	req, err := http.NewRequest(http.MethodGet, server.URL+"/api/hongguo/play", nil)
	if err != nil {
		t.Fatal(err)
	}
	response, err := d.doPreparedCatalogRequest(req, 0, nil)
	if err != nil {
		t.Fatalf("HTTP/1.1 fallback retry failed: %v", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("unexpected status %d", response.StatusCode)
	}
	if len(hosts) != 1 || hosts[0] != server.Listener.Addr().String() {
		t.Fatalf("first attempt did not hit the test server: %v", hosts)
	}
	if !transport.failed {
		t.Fatal("transport did not return the TLS protocol alert")
	}
}

func TestDoPreparedCatalogRequestRetriesWithH2AfterHttp11Alert(t *testing.T) {
	var dialCalls int32
	var handlerCalls int32
	server := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&handlerCalls, 1)
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte(`{"ok":true}`))
	}))
	defer server.Close()
	server.TLS.NextProtos = []string{"h2"}
	defaultDialer := &net.Dialer{Timeout: 10 * time.Second}
	base := server.Client().Transport.(*http.Transport).Clone()
	base.TLSClientConfig.InsecureSkipVerify = true
	base.ForceAttemptHTTP2 = true
	base.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
		if atomic.AddInt32(&dialCalls, 1) <= 2 {
			return nil, errors.New("remote error: tls: no application protocol")
		}
		return defaultDialer.DialContext(ctx, network, address)
	}
	d := &Downloader{
		client:  &http.Client{Transport: base, Timeout: 30 * time.Second},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	req, err := http.NewRequest(http.MethodGet, server.URL+"/api/hongguo/play", nil)
	if err != nil {
		t.Fatal(err)
	}
	response, err := d.doPreparedCatalogRequest(req, 0, nil)
	if err != nil {
		t.Fatalf("h2 fallback retry failed: %v", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("unexpected status %d", response.StatusCode)
	}
	if got := atomic.LoadInt32(&handlerCalls); got != 1 {
		t.Fatalf("expected a single successful handler call, got %d", got)
	}
	if got := atomic.LoadInt32(&dialCalls); got != 3 {
		t.Fatalf("expected http/1.1 then h2 fallback attempts, got %d dial attempts", got)
	}
}

type fnTransport struct {
	fn func(req *http.Request) (*http.Response, error)
}

func (t *fnTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	return t.fn(req)
}

type emptyBodyTransport struct {
	hosts  []string
	bodies []string
	calls  int
}

func (t *emptyBodyTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	t.hosts = append(t.hosts, req.URL.Host)
	body := t.bodies[min(t.calls, len(t.bodies)-1)]
	t.calls++
	return &http.Response{StatusCode: http.StatusOK, Header: http.Header{}, Body: io.NopCloser(strings.NewReader(body)), Request: req}, nil
}

func TestHongguoAppRequestRetriesEmptyBodyOnFallbackHost(t *testing.T) {
	transport := &emptyBodyTransport{bodies: []string{"", `{"code":"0","data":{"ok":true}}`}}
	d := &Downloader{
		cfg:     Config{Retries: 2},
		client:  &http.Client{Transport: transport},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	result, err := d.hongguoAppRequest(context.Background(), http.MethodGet, "/novel/player/video_model/v1/", url.Values{}, nil)
	if err != nil {
		t.Fatalf("empty-body retry failed: %v", err)
	}
	if result == nil {
		t.Fatal("no result parsed")
	}
	wantFirst := strings.TrimPrefix(hongguoAppBaseURL, "https://")
	wantSecond := strings.TrimPrefix(hongguoAppFallbackBaseURL, "https://")
	if len(transport.hosts) != 2 || transport.hosts[0] != wantFirst || transport.hosts[1] != wantSecond {
		t.Fatalf("expected fallback host switch, got %v", transport.hosts)
	}
}

func TestUnwrapHTTPTransportThroughWrappers(t *testing.T) {
	base := &http.Transport{TLSClientConfig: &tls.Config{MinVersion: tls.VersionTLS13}}
	wrapped := &huangguoBrowserTransport{base: &cdnTransport{base: base}}
	got := unwrapHTTPTransport(wrapped)
	if got != base {
		t.Fatalf("unwrap returned %v, want base transport", got)
	}
	if unwrapHTTPTransport(&http.Transport{}) == nil {
		t.Fatal("unwrap should return plain transports directly")
	}
}
