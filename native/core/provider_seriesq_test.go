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

func TestSeriesQStableEpisodeOrdering(t *testing.T) {
	for _, source := range []string{sourceDramasQ, sourceChinaQ} {
		t.Run(source, func(t *testing.T) {
			id, prefix, detail := "123", "/vodplay/123/", "/detail/123.html"
			if source == sourceChinaQ {
				id, prefix, detail = "tv-cn/123", "/tv-cn/123/", "/tv-cn/123/"
			}
			body := `<a href="` + prefix + `20261207.html">20261207</a>` +
				`<a href="` + prefix + `sp10.html">特別篇十</a>` +
				`<a href="` + prefix + `ep10.html">第10集</a>` +
				`<a href="` + prefix + `20261206.html">20261206</a>` +
				`<a href="` + prefix + `sp2.html">特別篇二</a>` +
				`<a href="` + prefix + `ep2.html">第2集</a>`
			d := sourceFixtureDownloader(t, func(request *http.Request) (*http.Response, error) {
				if request.URL.Path != detail {
					t.Fatalf("unexpected request: %s", request.URL)
				}
				return sourceFixtureResponse(request, 200, body), nil
			})
			adapter := newSeriesQAdapter(source)
			_, _, chapters, err := adapter.detail(context.Background(), d, id)
			if err != nil {
				t.Fatal(err)
			}
			want := []string{"ep2", "ep10", "20261206", "20261207", "sp2", "sp10"}
			if len(chapters) != len(want) {
				t.Fatalf("chapters: %+v", chapters)
			}
			identities := map[string]int{}
			for i, token := range want {
				if !strings.HasSuffix(chapters[i].PageURL, "/"+token+".html") {
					t.Fatalf("order[%d]: %s", i, chapters[i].PageURL)
				}
				identities[chapters[i].ID] = chapterEpisodeNumber(chapters[i], 0)
			}
			body = `<a href="` + prefix + `20261208.html">20261208</a>` + body
			_, _, updated, err := adapter.detail(context.Background(), d, id)
			if err != nil {
				t.Fatal(err)
			}
			for _, chapter := range updated {
				if previous, ok := identities[chapter.ID]; ok && !strings.Contains(chapter.PageURL, "/sp") && chapterEpisodeNumber(chapter, 0) != previous {
					t.Fatalf("episode identity renumbered: %s", chapter.ID)
				}
			}
		})
	}
}
