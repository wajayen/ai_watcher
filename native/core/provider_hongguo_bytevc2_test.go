package core

import (
	"context"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

type byteVC2SplitTransport struct{}

func (t *byteVC2SplitTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	var body string
	switch {
	case strings.Contains(req.URL.Path, "/api/hongguo/play"):
		body = hongguoDjapiBvc2Body
	case strings.HasSuffix(req.URL.Path, "/ep1.mp4"):
		body = "ftypbvc2 encrypted vvc payload bytes"
	default:
		body = "ftypisom avc1 payload bytes"
	}
	return &http.Response{
		StatusCode: http.StatusPartialContent,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(body)),
		Request:    req,
	}, nil
}

const hongguoDjapiBvc2Body = `{"parse":null,"jx":null,"key_urls":[{"name":"1080p","src":"https://cdn.hongguo-test.test/ep1.mp4","kid":"aabbccddeeff00112233445566778899","spade_a":"kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A9rLy+TNig=="},{"name":"720p","src":"https://cdn.hongguo-test.test/ep2.mp4","kid":"aabbccddeeff00112233445566778899","spade_a":"kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A9rLy+TNig=="}]}`

func TestHongguoByteVC2FallbackVariant(t *testing.T) {
	d := &Downloader{
		client:  &http.Client{Transport: &byteVC2SplitTransport{}, Timeout: 10 * time.Second},
		limiter: newRequestLimiter(4, 50*time.Millisecond),
	}
	media, err := d.resolveHongguoPlaybackAPI(context.Background(), "123456", "654321")
	if err != nil {
		t.Fatalf("resolveHongguoPlaybackAPI failed: %v", err)
	}
	if media.URL != "https://cdn.hongguo-test.test/ep2.mp4" {
		t.Fatalf("expected plain fallback variant, got %q", media.URL)
	}
	if media.Quality != 720 {
		t.Fatalf("expected fallback quality 720, got %d", media.Quality)
	}
}
