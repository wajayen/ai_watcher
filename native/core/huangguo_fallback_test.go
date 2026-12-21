package core

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"testing"
)

func TestHuangguoFallbackHealth(t *testing.T) {
	ctx := context.Background()
	d := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
		return sourceFixtureResponse(r, 403, "blocked"), nil
	})
	_, _, err := d.fetchHuangguoVideoDetail(ctx, "video/test")
	var b *requestBackoff
	if !errors.As(err, &b) || b.status != 403 || !strings.Contains(err.Error(), "黃果舊版") {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		id, eps string
		ok      bool
	}{{"123", "2,1", true}, {"124", "1,2", false}, {"123", "1,1", false}, {"123", "1", false}} {
		d := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/detail/123/" {
				return sourceFixtureResponse(r, 200, "<html></html>"), nil
			}
			if r.URL.Path != "/api/videos/123" {
				t.Fatal(r.URL.Path)
			}
			rows := []string{}
			for _, ep := range strings.Split(tc.eps, ",") {
				rows = append(rows, `{"ep_num":`+ep+`,"status":1}`)
			}
			return sourceFixtureResponse(r, 200, `{"status":1,"data":{"id":`+tc.id+`,"title":"合成短劇","episode_count":2,"episodes":[`+strings.Join(rows, ",")+`]}}`), nil
		})
		_, ch, err := d.fetchHuangguoAIDetail(ctx, "123")
		if (err == nil) != tc.ok || tc.ok && (len(ch) != 2 || ch[0].EpisodeString(1) != "1" || ch[1].EpisodeString(2) != "2") {
			t.Fatal(tc, ch, err)
		}
	}
}
func TestHuangguoFallbackList(t *testing.T) {
	e := sourceFixtureEngine(t, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path == "/api/videos" {
			return sourceFixtureResponse(r, 200, `{"status":1,"data":{"items":[{"id":123,"title":"合成短劇"}]}}`), nil
		}
		return sourceFixtureResponse(r, 200, "{}"), nil
	})
	page, err := newHuangguoAIProviderAdapter().catalog(context.Background(), e, 1, "")
	if err != nil || len(page.Items) != 1 || page.Items[0].SourceID != "123" {
		t.Fatal(page, err)
	}
}

func TestAIPartialHTML(t *testing.T) {
	for _, links := range []string{`<a href="/video/123/1/">第1集</a>`, `<a href="/video/123/2/">第2集</a>`, `<a href="/video/123/1/">第1集</a><a href="/video/123/2/">第1集</a>`} {
		d := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
			if r.URL.Path == "/detail/123/" {
				return sourceFixtureResponse(r, 200, `<div class="hg-web-detail__meta">共2集</div>`+links), nil
			}
			return sourceFixtureResponse(r, 200, `{"status":1,"data":{"id":123,"title":"合成測試","episode_count":2,"episodes":[{"ep_num":2,"status":1},{"ep_num":1,"status":1}]}}`), nil
		})
		_, ch, err := d.fetchHuangguoAIDetail(context.Background(), "123")
		if err != nil || len(ch) != 2 {
			t.Fatal(err, ch)
		}
		_, ch, err = d.fetchHuangguoAIDetail(context.WithValue(context.Background(), aiExpectedCount{}, 3), "123")
		if err == nil || len(ch) > 0 {
			t.Fatal("short fallback accepted")
		}
	}
}

func TestAIPagingPinnedAndRepeated(t *testing.T) {
	e := sourceFixtureEngine(t, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path != "/api/videos" {
			return sourceFixtureResponse(r, 200, "{}"), nil
		}
		id := "123"
		if r.URL.Query().Get("page") != "1" {
			id = "124"
		}
		return sourceFixtureResponse(r, 200, `{"status":1,"data":{"items":[{"id":`+id+`,"title":"合成劇集"}]}}`), nil
	})
	for i := 1; i <= 3; i++ {
		result, err := e.nativeCatalog(context.Background(), nativeInput{Source: sourceHuangguoAI, Page: i, Force: true})
		if (err != nil) != (i == 3) {
			t.Fatal(i, result, err)
		}
		if i == 1 {
			e.mu.Lock()
			if e.catalogStates[sourceHuangguoAI].AIPageMode != "json" {
				t.Error("route missing")
			}
			e.mu.Unlock()
		}
	}
	if page := e.nativeCached(sourceHuangguoAI); page.Page != 2 || len(page.Items) != 2 {
		t.Fatal(page)
	}
}
