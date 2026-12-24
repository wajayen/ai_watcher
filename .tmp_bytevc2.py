import sys
sys.stdout.reconfigure(encoding='utf-8')

new_file = '''package core

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"sort"
)

const hongguoByteVC2ProbeBytes = 131072

// probeByteVC2Container 讀取媒體開頭位元組，判斷 MP4 容器是否使用
// ExoPlayer 無法解碼的 ByteVC2（VVC 系）編碼。
func probeByteVC2Container(ctx context.Context, d *Downloader, media providerMedia) (bool, error) {
	if media.URL == "" {
		return false, nil
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, media.URL, nil)
	if err != nil {
		return false, err
	}
	request.Header.Set("Range", "bytes=0-131071")
	request.Header.Set("User-Agent", userAgent)
	if strings.TrimSpace(media.Referer) != "" {
		request.Header.Set("Referer", media.Referer)
	}
	response, err := d.client.Do(request)
	if err != nil {
		return false, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK && response.StatusCode != http.StatusPartialContent {
		return false, nil
	}
	head, err := io.ReadAll(io.LimitReader(response.Body, hongguoByteVC2ProbeBytes))
	if err != nil {
		return false, err
	}
	return bytes.Contains(head, []byte("bvc2")), nil
}

// preferHongguoPlainVariant 當選中的播放地址是 ByteVC2 容器時，
// 依畫質由高至低改選第一個未加密的備援線路，避免播放器解碼失敗。
func (d *Downloader) preferHongguoPlainVariant(ctx context.Context, selected *providerMedia) (bool, error) {
	if len(selected.Variants) == 0 {
		return false, nil
	}
	encrypted, err := probeByteVC2Container(ctx, d, *selected)
	if err != nil {
		return false, err
	}
	if !encrypted {
		return false, nil
	}
	ordered := append([]providerMedia(nil), selected.Variants...)
	sort.SliceStable(ordered, func(i, j int) bool { return ordered[i].Quality > ordered[j].Quality })
	probed := 0
	for _, candidate := range ordered {
		if probed >= 4 {
			break
		}
		probed++
		plain, err := probeByteVC2Container(ctx, d, candidate)
		if err != nil {
			continue
		}
		if !plain {
			candidate.Variants = nil
			*selected = candidate
			return true, nil
		}
	}
	return false, nil
}
'''

p = 'native/core/provider_hongguo_bytevc2.go'
open(p, 'w', encoding='utf-8', newline='\n').write(new_file)

old = '''	if selected.URL != "" {
		selected.Variants = variants
		return selected, nil
	}'''
assert old in open('native/core/provider_hongguo_playback.go', encoding='utf-8').read()
s = open('native/core/provider_hongguo_playback.go', encoding='utf-8').read()
new = '''	if selected.URL != "" {
		selected.Variants = variants
		if swapped, err := d.preferHongguoPlainVariant(ctx, &selected); err == nil && swapped {
			return selected, nil
		}
		return selected, nil
	}'''
assert s.count(old) == 1
s = s.replace(old, new)
open('native/core/provider_hongguo_playback.go', 'w', encoding='utf-8', newline='\n').write(s)

test_file = '''package core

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
	body := "ftypisom bvc2 plain avc1 payload"
	if strings.HasSuffix(req.URL.Path, "/ep1.mp4") {
		body = "ftypbvc2 encrypted vvc payload bytes"
	}
	return &http.Response{
		StatusCode: http.StatusPartialContent,
		Header:     http.Header{},
		Body:       io.NopCloser(strings.NewReader(body)),
		Request:    req,
	}, nil
}

const hongguoDjapiBvc2Body = `{"key_urls":[{"name":"1080p","src":"https://cdn.hongguo-test.test/ep1.mp4","kid":"00000000000000000000000000000000","spade_a":"mr8T+VS/E/hbvhz5VL4c9lWwEvdasBL4W78T91q/E/ZZsAAAAAAAAA=="},{"name":"720p","src":"https://cdn.hongguo-test.test/ep2.mp4","kid":"00000000000000000000000000000000","spade_a":"mr8T+VS/E/hbvhz5VL4c9lWwEvdasBL4W78T91q/E/ZZsAAAAAAAAA=="}]}`

func TestHongguoByteVC2FallbackVariant(t *testing.T) {
	d := &Downloader{
		cfg:     Config{dataDir: t.TempDir()},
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
'''
open('native/core/provider_hongguo_bytevc2_test.go', 'w', encoding='utf-8', newline='\n').write(test_file)
print('done')
