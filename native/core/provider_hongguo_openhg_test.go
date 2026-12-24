package core

import (
	"context"
	"io"
	"net/http"
	"strings"
	"testing"
	"time"
)

type interceptAllTransport struct {
	body string
}

func (t *interceptAllTransport) RoundTrip(req *http.Request) (*http.Response, error) {
	body := t.body
	if strings.Contains(req.URL.Path, "/service/2/device_register/") {
		body = `{"device_id_str":"7123456789012","install_id_str":"7987654321098","new_user":1}`
	}
	return &http.Response{
		StatusCode: http.StatusOK,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(body)),
		Request:    req,
	}, nil
}

const hongguoV5CENCBody = `{"code":0,"data":{"video_model":{"video_id":"7648966699399531544","video_duration":128.5,"url_expire":1780000000,"video_list":[{"main_url":"https://cdn.hongguo-test.test/ep1.mp4","encryption_method":"cenc-aes-ctr","spade_a":"mr8T+VS/E/hbvhz5VL4c9lWwEvdasBL4W78T91q/E/ZZsAAAAAAAAA==","definition":"1080p","quality":"high"}]}}}`

func TestHongguoOpenHGCENCFallbackKey(t *testing.T) {
	transport := &interceptAllTransport{body: hongguoV5CENCBody}
	d := &Downloader{
		cfg:     Config{dataDir: t.TempDir()},
		client:  &http.Client{Transport: transport, Timeout: 10 * time.Second},
		limiter: newRequestLimiter(3, 250*time.Millisecond),
	}
	media, err := d.resolveHongguoOpenHGMedia(context.Background(), "7648966699399531544")
	if err != nil {
		t.Fatalf("resolveHongguoOpenHGMedia failed: %v", err)
	}
	if media.URL != "https://cdn.hongguo-test.test/ep1.mp4" {
		t.Fatalf("unexpected stream url: %q", media.URL)
	}
	if len(media.CENCKey) != 16 {
		t.Fatalf("expected 16-byte fallback key, got %d bytes", len(media.CENCKey))
	}
	for i, b := range media.CENCKey {
		if b != 0 {
			t.Fatalf("fallback key byte %d = %#02x, want 0x00", i, b)
		}
	}
}
