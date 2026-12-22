//go:build live18jav

package core

import (
	"context"
	"net/http"
	"testing"
	"time"
)

func TestLive18JavEntryTrace(t *testing.T) {
	engine, err := newNativeEngine(mustTempDir(t))
	if err != nil {
		t.Fatal(err)
	}
	d := engine.downloader
	orig := d.client.Transport
	d.client.Transport = traceTransport{inner: orig, t: t}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	start := time.Now()
	page, err := engine.nativeCatalog(ctx, nativeInput{Source: source18JAV, Page: 1, Force: true})
	t.Logf("elapsed=%s err=%v items=%d", time.Since(start), err, len(page.Items))
}

type traceTransport struct {
	inner http.RoundTripper
	t     *testing.T
}

func (tr traceTransport) RoundTrip(request *http.Request) (*http.Response, error) {
	start := time.Now()
	resp, err := tr.inner.RoundTrip(request)
	status := "-"
	if resp != nil {
		status = resp.Status
	}
	tr.t.Logf("roundtrip %s %s elapsed=%s err=%v status=%s", request.Method, request.URL, time.Since(start), err, status)
	return resp, err
}

func TestLive18JavEdgeDirect(t *testing.T) {
	u := newEdgeUnlocker(mustTempDir(t))
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	defer cancel()
	start := time.Now()
	html, err := u.fetchPage(ctx, "https://18jav.tv/")
	t.Logf("edge elapsed=%s err=%v htmlLen=%d", time.Since(start), err, len(html))
	if err == nil {
		t.Logf("accepted=%v", edgePageAccepted("https://18jav.tv/", "https://18jav.tv/", html))
	}
}
