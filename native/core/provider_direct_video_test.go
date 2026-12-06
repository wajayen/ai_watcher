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
