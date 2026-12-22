package core

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

type schemeFallbackTransport struct {
	schemes *[]string
	body    string
}

func (t *schemeFallbackTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	*t.schemes = append(*t.schemes, req.URL.Scheme)
	if req.URL.Scheme == "https" {
		return nil, errors.New("remote error: tls: no application protocol")
	}
	return &http.Response{
		StatusCode: http.StatusOK,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(t.body)),
		Request:    req,
	}, nil
}

func TestHongguoPlaybackAPIFallsBackToPlainHTTPAfterTLSError(t *testing.T) {
	var schemes []string
	transport := &schemeFallbackTransport{schemes: &schemes, body: `{"parse":null,"jx":null,"key_urls":[]}`}
	d := &Downloader{
		client:  &http.Client{Transport: transport, Timeout: 10 * time.Second},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	_, err := d.resolveHongguoPlaybackAPI(context.Background(), "7648960473907350552", "7648966699399531544")
	if !strings.Contains(strings.Join(schemes, ","), "http") {
		t.Fatalf("expected plain HTTP fallback attempt, schemes=%v err=%v", schemes, err)
	}
	if err == nil {
		t.Fatal("expected decoding error from empty key_urls fixture")
	}
}

func TestIsTLSProtocolFailure(t *testing.T) {
	if !isTLSProtocolFailure(errors.New("remote error: tls: no application protocol")) {
		t.Fatal("TLS alert should be recognized")
	}
	if isTLSProtocolFailure(errors.New("connection refused")) {
		t.Fatal("non-TLS error should not trigger fallback")
	}
	if isTLSProtocolFailure(nil) {
		t.Fatal("nil error should not trigger fallback")
	}
}
