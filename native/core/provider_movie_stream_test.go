package core

import (
	"context"
	"encoding/base64"
	"net/http"
	"strings"
	"testing"
)

func TestMovieStreamTitleAndCategory(t *testing.T) {
	if got := movieStreamTitle(2, "720P"); got != "分流2 · 720P" {
		t.Fatal(got)
	}
	if got := movieStreamTitle(1, ""); got != "分流1" {
		t.Fatal(got)
	}
	for _, name := range []string{"電影", "動作片", "劇情片"} {
		if !isMovieCategory(name) {
			t.Fatal(name)
		}
	}
	for _, name := range []string{"", "短劇", "動漫", "陸劇"} {
		if isMovieCategory(name) {
			t.Fatal(name)
		}
	}
}

func TestGimyaiMovieDetailUsesStreamTitles(t *testing.T) {
	d := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path == "/detail/abc.html" {
			return sourceFixtureResponse(r, 200, `<nav class="crumb"><a href="/genre/3.html">動作片</a></nav>`+
				`<div class="route-title">1080P</div><div class="eps"><a href="/play/k1.html">在線播放</a></div>`+
				`<div class="route-title">720P</div><div class="eps"><a href="/play/k2.html">在線播放</a></div>`), nil
		}
		return sourceFixtureResponse(r, 200, "{}"), nil
	})
	drama, chapters, err := d.fetchGimyaiDetail(context.Background(), "abc")
	if err != nil || len(chapters) != 2 {
		t.Fatal(err, chapters)
	}
	if chapters[0].Title != "分流1 · 1080P" || chapters[1].Title != "分流2 · 720P" {
		t.Fatal(chapters[0].Title, chapters[1].Title, drama.CategoryName)
	}
	if chapters[0].CurrentEpisode.String() != "1" || chapters[1].CurrentEpisode.String() != "2" {
		t.Fatal(chapters[0].CurrentEpisode, chapters[1].CurrentEpisode)
	}
}

func TestMvffmMovieDetailUsesStreamTitles(t *testing.T) {
	encode := func(u string) string { return base64.StdEncoding.EncodeToString([]byte(u)) }
	d := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
		if r.URL.Path == "/movies/abc/" {
			return sourceFixtureResponse(r, 200,
				`<script>var videourls : [{"source":1,"url":"`+encode("https://cdn.example.com/a.m3u8")+`","type":"m3u8","ep":1,"qname":"1080P"},{"source":2,"url":"`+encode("https://cdn.example.com/b.mp4")+`","type":"mp4","ep":1,"qname":"720P"}];</script>`), nil
		}
		return sourceFixtureResponse(r, 200, "{}"), nil
	})
	_, chapters, err := d.fetchMvffmDetail(context.Background(), "abc")
	if err != nil || len(chapters) != 2 {
		t.Fatal(err, chapters)
	}
	if chapters[0].Title != "分流1 · 1080P" || chapters[1].Title != "分流2 · 720P" {
		t.Fatal(chapters[0].Title, chapters[1].Title)
	}
	if !strings.Contains(chapters[0].VideoURL, "cdn.example.com/a.m3u8") {
		t.Fatal(chapters[0].VideoURL)
	}
}
