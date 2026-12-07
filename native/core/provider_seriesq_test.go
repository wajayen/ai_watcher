package core

import (
	"context"
	"net/http"
	"strings"
	"testing"
)

func TestSeriesQCatalogAndEpisodes(t *testing.T) {
	for _, source := range []string{sourceDramasQ, sourceChinaQ} {
		t.Run(source, func(t *testing.T) {
			base := "https://dramasq.io"
			detail := "/detail/123.html"
			episode := "/vodplay/123/ep1.html"
			id := "123"
			api := "/drq/123/ep1"
			if source == sourceChinaQ {
				base = "https://chinaq.fun"
				detail = "/tv-kr/123/"
				episode = "/tv-kr/123/ep1.html"
				id = "tv-kr/123"
				api = "/qplays/123/ep1"
			}
			body := `<a href="` + detail + `"><div class="title sizing">Synthetic series</div><img src="/cover.jpg"></a>`
			items := parseSeriesQCatalog(source, body, base)
			if len(items) != 1 || items[0].SourceID != id || items[0].Title != "Synthetic series" {
				t.Fatalf("catalog: %+v", items)
			}
			d := sourceFixtureDownloader(t, func(request *http.Request) (*http.Response, error) {
				switch request.URL.Path {
				case detail:
					return sourceFixtureResponse(request, 200, `<h1>Synthetic</h1><a href="`+episode+`">第1集</a>`), nil
				case api:
					return sourceFixtureResponse(request, 200, `{"video_plays":[{"v_data":"https://media.invalid/a.m3u8"},{"play_data":"https://media.invalid/b.m3u8"}]}`), nil
				default:
					t.Fatalf("unexpected request %s", request.URL)
					return nil, nil
				}
			})
			adapter := newSeriesQAdapter(source)
			_, _, chapters, err := adapter.detail(context.Background(), d, id)
			if err != nil || len(chapters) != 1 {
				t.Fatalf("detail: %+v %v", chapters, err)
			}
			media, err := adapter.playback(context.Background(), d, Task{Chapter: chapters[0]})
			if err != nil || !strings.HasSuffix(media.URL, "a.m3u8") || len(media.Variants) != 1 {
				t.Fatalf("media: %+v %v", media, err)
			}
		})
	}
}
