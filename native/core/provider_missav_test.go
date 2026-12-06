package core

import (
	"context"
	"net/http"
	"strings"
	"testing"
)

func TestParseMissavCardsFiltersNonVideoLinksAndDuration(t *testing.T) {
	html := `<a href="/en/sample-video"><span>01:23</span><span>Sample Drama</span></a>
<a href="/en/sample-video"><span>Duplicate title</span></a>
<a href="/en/genres/Drama">Drama</a>
<a href="https://outside.example.test/en/foreign-video">Foreign video</a>
<a href="/en/another-video">02:10</a>`

	items := parseMissavCards(html, "https://missav.ws/en/search/sample")
	if len(items) != 1 {
		t.Fatalf("expected one valid video card, got %d", len(items))
	}
	if items[0].SourceID != "sample-video" || items[0].Title != "Sample Drama" {
		t.Fatalf("unexpected parsed video card: %#v", items[0])
	}
}

func TestMissavPlaybackUsesAdvertisedPlaylistAndRedirectBase(t *testing.T) {
	pageURL := "https://missav.ws/en/sample-video"
	manifestURL := "https://surrit.com/player/index.m3u8?key=sample&part=1"
	redirectURL := "https://c.surrit.com/redirected/index.m3u8"
	d := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
		switch req.URL.String() {
		case pageURL:
			return sourceFixtureResponse(req, http.StatusOK, `<script>{"hls":"https:\/\/surrit.com\/player\/index.m3u8?key=sample&amp;part=1"}</script>`), nil
		case manifestURL:
			response := sourceFixtureResponse(req, http.StatusFound, "")
			response.Header.Set("Location", redirectURL)
			return response, nil
		case redirectURL:
			return sourceFixtureResponse(req, http.StatusOK, "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=1280x720\nvideo.m3u8\n"), nil
		default:
			t.Errorf("unexpected request: %s", req.URL)
			return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
		}
	})
	media, err := d.resolveMissavMedia(context.Background(), Task{Chapter: Chapter{PageURL: pageURL}})
	if err != nil || media.URL != redirectURL || len(media.Variants) != 1 ||
		media.Variants[0].URL != "https://c.surrit.com/redirected/video.m3u8" {
		t.Fatalf("unexpected playback media: %#v, %v", media, err)
	}
}

func TestMissavPlaybackTriesSecondIdentifierBeforeFirstExhaustsBudget(t *testing.T) {
	pageURL := "https://missav.ws/en/sample-video"
	first := "12345678-1234-1234-1234-123456789abc"
	second := "abcdefab-cdef-abcd-efab-cdefabcdefab"
	secondPlaylist := "https://surrit.com/" + second + "/playlist.m3u8"
	var probes int
	d := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
		switch req.URL.String() {
		case pageURL:
			return sourceFixtureResponse(req, http.StatusOK, first+" "+second), nil
		case secondPlaylist:
			probes++
			return sourceFixtureResponse(req, http.StatusOK, "#EXTM3U\n#EXTINF:2,\nvideo.ts\n"), nil
		default:
			probes++
			return sourceFixtureResponse(req, http.StatusNotFound, ""), nil
		}
	})
	media, err := d.resolveMissavMedia(context.Background(), Task{Chapter: Chapter{PageURL: pageURL}})
	if err != nil || media.URL != secondPlaylist || probes != 2 {
		t.Fatalf("expected second identifier on probe 2, got %q, %d probes, %v", media.URL, probes, err)
	}
}

func TestMissavPlaybackReportsBrowserChallengeAtPage(t *testing.T) {
	pageURL := "https://missav.ws/en/sample-video"
	d := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
		if req.URL.String() != pageURL {
			t.Fatalf("unexpected request: %s", req.URL)
		}
		response := sourceFixtureResponse(req, http.StatusForbidden, "")
		response.Header.Set("Cf-Mitigated", "challenge")
		return response, nil
	})
	_, err := d.resolveMissavMedia(context.Background(), Task{Chapter: Chapter{PageURL: pageURL}})
	if err == nil || !strings.Contains(err.Error(), "影片頁存取受限") || !strings.Contains(err.Error(), "HTTP 403") {
		t.Fatalf("expected the browser challenge at the page, got %v", err)
	}
}

func TestMissavGenreSlugRejectsForeignAndNonGenrePaths(t *testing.T) {
	if slug, ok := missavGenreSlug("/dm96/en/genres/Hd", "https://missav.ws"); !ok || slug != "Hd" {
		t.Fatalf("expected valid genre slug, got %q, %v", slug, ok)
	}
	for _, href := range []string{
		"https://outside.example.test/en/genres/hd",
		"/en/sample-video",
		"/en/genres/invalid_slug",
	} {
		if slug, ok := missavGenreSlug(href, "https://missav.ws"); ok {
			t.Errorf("unexpectedly accepted %q as genre %q", href, slug)
		}
	}
}

func TestParseMissavPlayerUUIDsDeduplicatesSyntheticIDs(t *testing.T) {
	first := "12345678-1234-1234-1234-123456789abc"
	second := "abcdefab-cdef-abcd-efab-cdefabcdefab"
	got := parseMissavPlayerUUIDs("https://surrit.com/" + first + "/playlist.m3u8 " + first + " " + second)
	if len(got) != 2 || got[0] != first || got[1] != second {
		t.Fatalf("unexpected player UUIDs: %#v", got)
	}
}

func TestParseMissavPlaylistVariantsResolvesAndLabelsVariants(t *testing.T) {
	playlist := "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480\n480/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2000000,NAME=1080p\nhttps://media.example.test/full.m3u8\n"
	got := parseMissavPlaylistVariants(playlist, "https://media.example.test/master.m3u8", "https://missav.ws/en/sample-video")
	if len(got) != 2 {
		t.Fatalf("expected two playlist variants, got %d", len(got))
	}
	if got[0].URL != "https://media.example.test/480/index.m3u8" || got[0].Quality != 480 {
		t.Fatalf("unexpected first variant: %#v", got[0])
	}
	if got[1].URL != "https://media.example.test/full.m3u8" || got[1].Quality != 1080 {
		t.Fatalf("unexpected second variant: %#v", got[1])
	}
}
