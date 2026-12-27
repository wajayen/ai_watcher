import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')

stream = pathlib.Path('native/core/provider_movie_stream.go')
stream.write_text('''package core

import (
\t"fmt"
\t"strings"
)

// isMovieCategory 判斷站源分類是否為電影類（電影、動作片、劇情片…）。
func isMovieCategory(name string) bool {
\tname = strings.TrimSpace(name)
\tif name == "" {
\t\treturn false
\t}
\tif strings.Contains(name, "電影") {
\t\treturn true
\t}
\treturn strings.HasSuffix(name, "片") && len([]rune(name)) <= 6
}

// movieStreamTitle 把同一部電影的多條播放線路標成「分流N」，
// 有線路或畫質名稱時附加其後（例：分流2 · 720P）。
func movieStreamTitle(index int, extra string) string {
\textra = strings.TrimSpace(extra)
\tif extra == "" {
\t\treturn fmt.Sprintf("分流%d", index)
\t}
\treturn fmt.Sprintf("分流%d · %s", index, extra)
}
''', encoding='utf-8')

g = pathlib.Path('native/core/provider_gimyai.go')
t = g.read_text(encoding='utf-8')
first_old = '''\t\t\tepTitle := cleanText(ep[3])
\t\t\tif epTitle == "" {
\t\t\t\tepTitle = fmt.Sprintf("第%d集", len(chapters)+1)
\t\t\t}
\t\t\tif multiRoute && routeName != "" {
\t\t\t\tepTitle = routeName + " · " + epTitle
\t\t\t}
\t\t\tidx := len(chapters) + 1'''
first_new = '''\t\t\tepTitle := cleanText(ep[3])
\t\t\tif isMovieCategory(drama.CategoryName) {
\t\t\t\tepTitle = movieStreamTitle(len(chapters)+1, routeName)
\t\t\t} else {
\t\t\t\tif epTitle == "" {
\t\t\t\t\tepTitle = fmt.Sprintf("第%d集", len(chapters)+1)
\t\t\t\t}
\t\t\t\tif multiRoute && routeName != "" {
\t\t\t\t\tepTitle = routeName + " · " + epTitle
\t\t\t\t}
\t\t\t}
\t\t\tidx := len(chapters) + 1'''
print('gimyai 第一處:', t.count(first_old))
t = t.replace(first_old, first_new)
second_old = '''\t\t\tepTitle := cleanText(ep[3])
\t\t\tif epTitle == "" {
\t\t\t\tepTitle = fmt.Sprintf("第%d集", len(chapters)+1)
\t\t\t}
\t\t\tidx := len(chapters) + 1'''
second_new = '''\t\t\tepTitle := cleanText(ep[3])
\t\t\tif isMovieCategory(drama.CategoryName) {
\t\t\t\tepTitle = movieStreamTitle(len(chapters)+1, "")
\t\t\t} else if epTitle == "" {
\t\t\t\tepTitle = fmt.Sprintf("第%d集", len(chapters)+1)
\t\t\t}
\t\t\tidx := len(chapters) + 1'''
print('gimyai 第二處:', t.count(second_old))
t = t.replace(second_old, second_new)
g.write_text(t, encoding='utf-8')

m = pathlib.Path('native/core/provider_mvffm.go')
mt = m.read_text(encoding='utf-8')
old = 'title := fmt.Sprintf("%s 線路 %d", qname, idx)'
print('mvffm:', mt.count(old))
m.write_text(mt.replace(old, 'title := movieStreamTitle(idx, qname)'), encoding='utf-8')

test = pathlib.Path('native/core/provider_movie_stream_test.go')
test.write_text('''package core

import (
\t"context"
\t"encoding/base64"
\t"net/http"
\t"strings"
\t"testing"
)

func TestMovieStreamTitleAndCategory(t *testing.T) {
\tif got := movieStreamTitle(2, "720P"); got != "分流2 · 720P" {
\t\tt.Fatal(got)
\t}
\tif got := movieStreamTitle(1, ""); got != "分流1" {
\t\tt.Fatal(got)
\t}
\tfor _, name := range []string{"電影", "動作片", "劇情片"} {
\t\tif !isMovieCategory(name) {
\t\t\tt.Fatal(name)
\t\t}
\t}
\tfor _, name := range []string{"", "短劇", "動漫", "陸劇"} {
\t\tif isMovieCategory(name) {
\t\t\tt.Fatal(name)
\t\t}
\t}
}

func TestGimyaiMovieDetailUsesStreamTitles(t *testing.T) {
\td := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
\t\tif r.URL.Path == "/detail/abc.html" {
\t\t\treturn sourceFixtureResponse(r, 200, `<nav class="crumb"><a href="/genre/3.html">動作片</a></nav>`+
\t\t\t\t`<div class="route-title">1080P</div><div class="eps"><a href="/play/k1.html">在線播放</a></div>`+
\t\t\t\t`<div class="route-title">720P</div><div class="eps"><a href="/play/k2.html">在線播放</a></div>`), nil
\t\t}
\t\treturn sourceFixtureResponse(r, 200, "{}"), nil
\t})
\tdrama, chapters, err := d.fetchGimyaiDetail(context.Background(), "abc")
\tif err != nil || len(chapters) != 2 {
\t\tt.Fatal(err, chapters)
\t}
\tif chapters[0].Title != "分流1 · 1080P" || chapters[1].Title != "分流2 · 720P" {
\t\tt.Fatal(chapters[0].Title, chapters[1].Title, drama.CategoryName)
\t}
\tif chapters[0].CurrentEpisode.String() != "1" || chapters[1].CurrentEpisode.String() != "2" {
\t\tt.Fatal(chapters[0].CurrentEpisode, chapters[1].CurrentEpisode)
\t}
}

func TestMvffmMovieDetailUsesStreamTitles(t *testing.T) {
\tencode := func(u string) string { return base64.StdEncoding.EncodeToString([]byte(u)) }
\td := sourceFixtureDownloader(t, func(r *http.Request) (*http.Response, error) {
\t\tif r.URL.Path == "/movies/abc/" {
\t\t\treturn sourceFixtureResponse(r, 200,
\t\t\t\t`<script>var videourls : [{"source":1,"url":"`+encode("https://cdn.example.com/a.m3u8")+`","type":"m3u8","ep":1,"qname":"1080P"},{"source":2,"url":"`+encode("https://cdn.example.com/b.mp4")+`","type":"mp4","ep":1,"qname":"720P"}];</script>`), nil
\t\t}
\t\treturn sourceFixtureResponse(r, 200, "{}"), nil
\t})
\t_, chapters, err := d.fetchMvffmDetail(context.Background(), "abc")
\tif err != nil || len(chapters) != 2 {
\t\tt.Fatal(err, chapters)
\t}
\tif chapters[0].Title != "分流1 · 1080P" || chapters[1].Title != "分流2 · 720P" {
\t\tt.Fatal(chapters[0].Title, chapters[1].Title)
\t}
\tif !strings.Contains(chapters[0].VideoURL, "cdn.example.com/a.m3u8") {
\t\tt.Fatal(chapters[0].VideoURL)
\t}
}
''', encoding='utf-8')
