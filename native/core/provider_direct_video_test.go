package core

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestDirectVideoCategoryUsesSourceRouteAndPage(t *testing.T) {
	engine, err := newNativeEngine(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	defer engine.downloads.close()
	for _, source := range []string{sourceAVBebe, source18JAV, sourceTinyAVideo, sourceAVJoy} {
		categories, err := engine.nativeCategories(context.Background(), source, false)
		if err != nil || len(categories) < 3 {
			t.Fatalf("%s must expose its categories through the native entry point: %v, %v", source, categories, err)
		}
	}
	for _, fixture := range []struct {
		site                                 directVideoSite
		path, firstQuery, secondQuery, video string
	}{
		{tinyAVideoSite, "/japanese/new", "page=1", "page=2", "/video/sample"},
		{avJoySite, "/videos/japan", "page=2", "page=3", "/video/12/sample"},
	} {
		t.Run(fixture.site.id, func(t *testing.T) {
			calls := 0
			d := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
				want := []string{"", fixture.firstQuery}[calls]
				calls++
				if req.URL.Path != fixture.path || req.URL.RawQuery != want {
					t.Fatalf("unexpected category request: %s", req.URL)
				}
				body := "<a href='" + fixture.video + "'>Synthetic title</a>"
				if calls == 1 {
					body += "<a href='?" + fixture.firstQuery + "'>Next</a>"
				} else {
					body += "<a href='https://example.test" + fixture.path + "?" + fixture.secondQuery + "'>Foreign next</a>"
				}
				return sourceFixtureResponse(req, http.StatusOK, body), nil
			})
			for page := 1; page <= 2; page++ {
				result, err := fixture.site.catalogPage(context.Background(), d, page, "japanese")
				if err != nil || len(result.Items) != 1 || result.HasMore != (page == 1) {
					t.Fatalf("category page %d: %+v, %v", page, result, err)
				}
			}
			if validNativeCategory(fixture.site.id, "../outside") {
				t.Fatal("unknown route accepted")
			}
		})
	}
}

func TestDirectVideoCoverMetadata(t *testing.T) {
	items := avbebeSite.parseCatalog(`<a href="/archives/123">Synthetic title</a>
		<a href="/archives/123"><img data-src="//cover.example.test/full.jpg" src="data:image/gif;base64,fixture"></a>`)
	if len(items) != 1 || nativeNormalize(items[0]).Cover != "https://cover.example.test/full.jpg" {
		t.Fatalf("catalog did not attach the cover from the duplicate link: %#v", items)
	}
	if got := directVideoDetailCover(`<meta content="/cover.jpg" property="og:image">`, avbebeBaseURL+"/archives/123/"); got != avbebeBaseURL+"/cover.jpg" {
		t.Fatalf("detail cover: %q", got)
	}
}

func TestHuangdouRecognizesRestrictedEpisodes(t *testing.T) {
	detail := map[string]any{"pay_type": "money", "free_episodes": 1}
	if !huangdouEpisodeVIP(detail, map[string]any{"type": "coin"}, 2) ||
		!huangdouEpisodeVIP(detail, nil, 2) ||
		huangdouEpisodeVIP(detail, map[string]any{"type": "free"}, 3) ||
		huangdouEpisodeVIP(detail, nil, 1) {
		t.Fatal("paid episodes and explicit free episodes were not distinguished")
	}
	if flag := huangdouVIPFlag(map[string]any{"pay_type": "money"}); flag == nil || !*flag {
		t.Fatal("paid drama was not marked restricted")
	}
}

func TestHuangdouSkipsFailedAndPreviewRoutes(t *testing.T) {
	d := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
		switch req.URL.Path {
		case "/broken.m3u8":
			return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
		case "/full.m3u8":
			return sourceFixtureResponse(req, http.StatusOK, "#EXTM3U\n#EXTINF:3,\nsegment.ts\n"), nil
		default:
			t.Errorf("unexpected route: %s", req.URL.Path)
			return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
		}
	})
	data := map[string]any{
		"preview_m3u8": "/preview.m3u8",
		"lines": []any{
			map[string]any{"name": "free", "url": "/preview.m3u8"},
			map[string]any{"name": "free", "url": "/broken.m3u8"},
			map[string]any{"name": "backup", "url": "/full.m3u8"},
		},
	}
	media, err := d.resolveHuangdouRoutes(context.Background(), data, providerMedia{Referer: "https://fixture.example.test/"})
	if err != nil || media.URL != "https://fixture.example.test/full.m3u8" || media.Playlist == "" {
		t.Fatalf("failed to select full backup route: %q, %v", media.URL, err)
	}
}

func TestDirectVideoPlaybackPipeline(t *testing.T) {
	fixtureDir, playerExecutable := os.Getenv("WATCHER_STREAM_SMOKE_FIXTURE"), os.Getenv("WATCHER_STREAM_SMOKE_EXE")
	for _, stream := range []struct {
		kind, source, catalog, detail, first, playable string
	}{
		{"hls", sourceAVBebe, avbebeBaseURL + "/", avbebeBaseURL + "/archives/123/",
			"https://52cute.com/broken.m3u8", "https://52cute.com/start.m3u8"},
		{"mp4", sourceAVJoy, avJoyBaseURL + "/", avJoyBaseURL + "/video/123/sample/",
			"https://media-cdn3.avjoy.me/broken.mp4", "https://media-cdn3.avjoy.me/fixture.mp4"},
	} {
		t.Run(stream.kind, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 45*time.Second)
			defer cancel()

			manifest := []byte("#EXTM3U\n#EXT-X-TARGETDURATION:3\n#EXTINF:3,\nindex0.ts\n#EXT-X-ENDLIST\n")
			media := map[string][]byte{"fixture.mp4": []byte("synthetic mp4 bytes"), "index0.ts": []byte("synthetic segment")}
			if fixtureDir != "" {
				files, err := os.ReadDir(fixtureDir)
				if err != nil {
					t.Fatal(err)
				}
				for _, file := range files {
					data, err := os.ReadFile(filepath.Join(fixtureDir, file.Name()))
					if err != nil {
						t.Fatal(err)
					}
					if file.Name() == "index.m3u8" {
						manifest = data
					} else {
						media[file.Name()] = data
					}
				}
			}
			engine := sourceFixtureEngine(t, func(req *http.Request) (*http.Response, error) {
				switch req.URL.String() {
				case stream.catalog:
					body := "<a href='" + stream.detail + "'>Fixture title</a>"
					return sourceFixtureResponse(req, http.StatusOK, body), nil
				case stream.detail:
					body := "<title>Fixture title</title><script>['" + stream.first + "','" + stream.playable + "']</script>"
					return sourceFixtureResponse(req, http.StatusOK, body), nil
				case stream.first:
					return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
				case "https://52cute.com/start.m3u8":
					response := sourceFixtureResponse(req, http.StatusFound, "")
					response.Header.Set("Location", "/redirected/index.m3u8")
					return response, nil
				case "https://52cute.com/redirected/index.m3u8":
					return sourceFixtureResponse(req, http.StatusOK, string(manifest)), nil
				}
				if req.URL.Host == "52cute.com" && !strings.HasPrefix(req.URL.Path, "/redirected/") {
					t.Errorf("HLS segment resolved against the wrong path: %s", req.URL.Path)
				}
				if body, found := media[path.Base(req.URL.Path)]; found {
					recorder := httptest.NewRecorder()
					if strings.HasSuffix(req.URL.Path, ".mp4") {
						recorder.Header().Set("Content-Type", "video/mp4")
					} else {
						recorder.Header().Set("Content-Type", "video/mp2t")
					}
					http.ServeContent(recorder, req, path.Base(req.URL.Path), time.Time{}, bytes.NewReader(body))
					response := recorder.Result()
					response.Request = req
					return response, nil
				}
				return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
			})

			adapter, _ := nativeProviderForSource(stream.source)
			catalog, err := adapter.catalogPage(ctx, engine, 1, "")
			if err != nil || len(catalog.Items) != 1 {
				t.Fatalf("fixture catalog: %v, %v", catalog.Items, err)
			}
			item := catalog.Items[0]
			_, _, chapters, err := adapter.detailDrama(ctx, engine.downloader, item.SourceID)
			if err != nil || len(chapters) != 1 {
				t.Fatalf("fixture detail: %v, %v", chapters, err)
			}
			plan, err := engine.nativeResolve(ctx, nativeInput{Drama: nativeNormalize(item), Chapter: chapters[0], Force: true})
			if err != nil {
				t.Fatal(err)
			}
			defer engine.stream.server.Close()
			defer engine.nativeReleasePlayback(plan.Session)
			if stream.kind == "mp4" {
				if status, _ := readDirectFixture(t, plan.URL, ""); status != http.StatusNotFound {
					t.Fatalf("first MP4 route: got status %d", status)
				}
				backup, err := engine.nativeNextPlayback(ctx, plan.Session)
				if err != nil {
					t.Fatal(err)
				}
				defer engine.nativeReleasePlayback(backup.Session)
				plan = backup
				status, data := readDirectFixture(t, plan.URL, "bytes=1-3")
				if status != http.StatusPartialContent || !bytes.Equal(data, media["fixture.mp4"][1:4]) {
					t.Fatalf("MP4 range: got status %d and %d bytes", status, len(data))
				}
			} else {
				status, data := readDirectFixture(t, plan.URL, "")
				if status != http.StatusOK || !bytes.HasPrefix(data, []byte("#EXTM3U")) {
					t.Fatalf("proxied HLS manifest: got status %d", status)
				}
				var segmentURL string
				for _, line := range strings.Split(string(data), "\n") {
					if line = strings.TrimSpace(line); line == "" || strings.HasPrefix(line, "#") {
						continue
					}
					segmentURL = line
					break
				}
				if segmentURL == "" {
					t.Fatal("proxied manifest has no segment")
				}
				status, segment := readDirectFixture(t, segmentURL, "")
				if status != http.StatusOK || !bytes.Equal(segment, media["index0.ts"]) {
					t.Fatalf("HLS first segment: got status %d and %d bytes", status, len(segment))
				}
			}

			if playerExecutable != "" {
				report := filepath.Join(t.TempDir(), "stream-result.json")
				command := exec.CommandContext(ctx, playerExecutable, "--package-stream-smoke", report, plan.URL, stream.kind)
				command.Dir = filepath.Dir(playerExecutable)
				if cleanPath := os.Getenv("WATCHER_STREAM_SMOKE_PATH"); cleanPath != "" {
					for _, entry := range os.Environ() {
						if !strings.HasPrefix(strings.ToUpper(entry), "PATH=") {
							command.Env = append(command.Env, entry)
						}
					}
					command.Env = append(command.Env, "PATH="+cleanPath)
				}
				if output, err := command.CombinedOutput(); err != nil {
					evidence, _ := os.ReadFile(report)
					t.Fatalf("packaged player: %v, %s, %s", err, output, evidence)
				}
				data, err := os.ReadFile(report)
				var result struct {
					OK     bool
					Stream string
				}
				if err != nil || json.Unmarshal(data, &result) != nil || !result.OK || result.Stream != stream.kind {
					t.Fatalf("packaged player did not confirm playback: %s, %v", data, err)
				}
			}
		})
	}
}

func readDirectFixture(t *testing.T, address, byteRange string) (int, []byte) {
	t.Helper()
	req, err := http.NewRequest(http.MethodGet, address, nil)
	if err != nil {
		t.Fatal(err)
	}
	if byteRange != "" {
		req.Header.Set("Range", byteRange)
	}
	client := &http.Client{Timeout: 5 * time.Second}
	response, err := client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	body, err := io.ReadAll(response.Body)
	if err != nil {
		t.Fatal(err)
	}
	return response.StatusCode, body
}
