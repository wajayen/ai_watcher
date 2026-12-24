package core

import (
	"context"
	"sync"
	"testing"
	"time"
)

type fakeEdgeFetcher struct {
	mu       sync.Mutex
	calls    int
	gate     chan struct{}
	html     string
	cookies  []string
}

func (f *fakeEdgeFetcher) fetchPage(ctx context.Context, targetURL string) (string, error) {
	f.mu.Lock()
	f.calls++
	f.mu.Unlock()
	if f.gate != nil {
		select {
		case <-f.gate:
		case <-ctx.Done():
			return "", ctx.Err()
		}
	}
	return f.html, nil
}

func (f *fakeEdgeFetcher) clearanceCookies(ctx context.Context, targetURL string) ([]string, error) {
	return f.cookies, nil
}

func TestUnlockOriginSharesConcurrentCFVerification(t *testing.T) {
	edge := &fakeEdgeFetcher{gate: make(chan struct{}), html: "<html>ok</html>", cookies: []string{"cf_clearance=abc"}}
	transport := &huangguoBrowserTransport{
		edge:      edge,
		cfCache:   make(map[string]cfUnlockEntry),
		cfFlights: make(map[string]*cfUnlockFlight),
	}
	var wg sync.WaitGroup
	results := make([]string, 8)
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(idx int) {
			defer wg.Done()
			html, cookies, err := transport.unlockOrigin(context.Background(), "https://missav.ws/video-1")
			if err != nil {
				t.Errorf("unlockOrigin 失敗：%v", err)
				return
			}
			if html != "<html>ok</html>" || len(cookies) != 1 || cookies[0] != "cf_clearance=abc" {
				t.Errorf("並行共享結果不一致：%q %v", html, cookies)
			}
			results[idx] = html
		}(i)
	}
	time.Sleep(150 * time.Millisecond)
	close(edge.gate)
	wg.Wait()
	if edge.calls != 1 {
		t.Fatalf("CF 驗證被重複觸發 %d 次，期望 1 次", edge.calls)
	}
	for _, r := range results {
		if r != "<html>ok</html>" {
			t.Fatalf("等待中的請求未取得共享結果：%q", r)
		}
	}
	html, _, err := transport.unlockOrigin(context.Background(), "https://missav.ws/video-2")
	if err != nil || html != "<html>ok</html>" || edge.calls != 1 {
		t.Fatalf("快取短路失效：err=%v html=%q calls=%d", err, html, edge.calls)
	}
}
