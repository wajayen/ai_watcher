import pathlib
content = '''package core

import (
\t"context"
\t"io"
\t"net/http"
\t"strings"
\t"testing"
\t"time"
)

type byteVC2SplitTransport struct{}

func (t *byteVC2SplitTransport) RoundTrip(req *http.Request) (*http.Response, error) {
\tvar body string
\tswitch {
\tcase strings.Contains(req.URL.Path, "/api/hongguo/play"):
\t\tbody = hongguoDjapiBvc2Body
\tcase strings.HasSuffix(req.URL.Path, "/ep1.mp4"):
\t\tbody = "ftypbvc2 encrypted vvc payload bytes"
\tdefault:
\t\tbody = "ftypisom avc1 payload bytes"
\t}
\treturn &http.Response{
\t\tStatusCode: http.StatusPartialContent,
\t\tHeader:     http.Header{},
\t\tBody:       io.NopCloser(strings.NewReader(body)),
\t\tRequest:    req,
\t}, nil
}

const hongguoDjapiBvc2Body = `{"parse":null,"jx":null,"key_urls":[{"name":"1080p","src":"https://cdn.hongguo-test.test/ep1.mp4","kid":"aabbccddeeff00112233445566778899","spade_a":"EQEmzhNYeXh5f3p4eWdBQBoeHRgiLnp7fn57e2ZmQkMdHxwYPT4YGRgYGxkYGBsYGxsaGRgYGxgbGxoYGxsaGxoaHWJzc1x1Mg=="},{"name":"720p","src":"https://cdn.hongguo-test.test/ep2.mp4","kid":"aabbccddeeff00112233445566778899","spade_a":"EQEmzhNYeXh5f3p4eWdBQBoeHRgiLnp7fn57e2ZmQkMdHxwYPT4YGRgYGxkYGBsYGxsaGRgYGxgbGxoYGxsaGxoaHWJzc1x1Mg=="}]}`

func TestHongguoByteVC2FallbackVariant(t *testing.T) {
\td := &Downloader{
\t\tclient:  &http.Client{Transport: &byteVC2SplitTransport{}, Timeout: 10 * time.Second},
\t\tlimiter: newRequestLimiter(4, 50*time.Millisecond),
\t}
\tmedia, err := d.resolveHongguoPlaybackAPI(context.Background(), "123456", "654321")
\tif err != nil {
\t\tt.Fatalf("resolveHongguoPlaybackAPI failed: %v", err)
\t}
\tif media.URL != "https://cdn.hongguo-test.test/ep2.mp4" {
\t\tt.Fatalf("expected plain fallback variant, got %q", media.URL)
\t}
\tif media.Quality != 720 {
\t\tt.Fatalf("expected fallback quality 720, got %d", media.Quality)
\t}
}
'''
pathlib.Path('native/core/provider_hongguo_bytevc2_test.go').write_bytes(content.encode('utf-8'))
print('written', len(content))
