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
	if media.URL != "https://cdn.hongguo-test.test/ep1.mp4" {
		t.Fatalf("expected bytevc2 1080p variant retained via decryption key, got %q", media.URL)
	}
	if media.Quality != 1080 {
		t.Fatalf("expected retained quality 1080, got %d", media.Quality)
	}
	if len(media.CENCKey) != 16 {
		t.Fatalf("expected 16-byte decryption key, got %d bytes", len(media.CENCKey))
	}
}

func TestHongguoSelectAppMediaByteVC2KeepsHighQuality(t *testing.T) {
	model := map[string]any{
		"video_duration": 240,
		"video_list": []any{
			map[string]any{
				"video_meta":   map[string]any{"codec_type": "bytevc2", "definition": "1080", "vheight": "1080"},
				"encrypt_info": map[string]any{"spade_a": hongguoByteVC2TestSpade},
				"main_url":     []any{"https://cdn.hongguo-test.test/ep1.mp4"},
			},
			map[string]any{
				"video_meta": map[string]any{"codec_type": "h264", "definition": "720", "vheight": "720"},
				"main_url":   []any{"https://cdn.hongguo-test.test/ep2.mp4"},
			},
		},
	}
	media, err := selectHongguoAppMedia(model)
	if err != nil {
		t.Fatalf("selectHongguoAppMedia failed: %v", err)
	}
	if media.URL != "https://cdn.hongguo-test.test/ep1.mp4" || media.Quality != 1080 || len(media.CENCKey) != 16 {
		t.Fatalf("expected bytevc2 1080p with decryption key, got url=%q quality=%d key=%d bytes", media.URL, media.Quality, len(media.CENCKey))
	}
}

const hongguoByteVC2TestSpade = "kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A9rLy+TNig=="
