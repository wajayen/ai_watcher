import sys, pathlib
sys.stdout.reconfigure(encoding='utf-8')

fallback = r'''package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"unicode"

	"golang.org/x/text/unicode/norm"
)

const (
	hemaBaseURL  = "https://www.kuaikaw.cn"
	xifanSiteURL = "https://xifanduanju.com"
	xifanAPIBase = "https://api.djjz.xss16.com/api/v3"
)

var hemaNextDataRegex = regexp.MustCompile(`(?s)<script id="__NEXT_DATA__" type="application/json">(.*?)</script>`)
var fallbackHTTPMediaRegex = regexp.MustCompile(`https?://[^\s"'\\]+\.(?:mp4|m3u8)`)

type hemaBook struct {
	BookID         string `json:"bookId"`
	BookName       string `json:"bookName"`
	CoverWap       string `json:"coverWap"`
	TotalChapterNum int    `json:"totalChapterNum"`
	StatusDesc     string `json:"statusDesc"`
}

type hemaChapter struct {
	ChapterID    string `json:"chapterId"`
	ChapterName  string `json:"chapterName"`
	ChapterIndex int    `json:"chapterIndex"`
	MP4          string `json:"mp4"`
	M3U8         string `json:"m3u8"`
	MP4720p      string `json:"mp4720p"`
	M3U8720p     string `json:"m3u8720p"`
}

func normalizeHongguoFallbackText(value string) string {
	normalized := norm.NFKC.String(strings.ToLower(strings.TrimSpace(value)))
	var b strings.Builder
	for _, r := range normalized {
		if unicode.IsLetter(r) || unicode.IsDigit(r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func hongguoFallbackTitleMatches(query, name string) bool {
	q := normalizeHongguoFallbackText(query)
	n := normalizeHongguoFallbackText(name)
	if q == "" || n == "" {
		return false
	}
	return strings.Contains(n, q) || strings.Contains(q, n)
}

func (d *Downloader) hemaSearchBooks(ctx context.Context, keyword string) ([]hemaBook, error) {
	payload, err := json.Marshal(map[string]any{"sourceType": 1, "keyword": keyword, "index": 1})
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, hemaBaseURL+"/seo/video/6007", strings.NewReader(string(payload)))
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", userAgent)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("pname", "www.kuaikaw.cn")
	req.Header.Set("Referer", hemaBaseURL+"/")
	req.Header.Set("Accept-Language", "zh-CN,zh;q=0.9")
	resp, err := d.doCatalogRequestWithTimeout(req, providerTimeout)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, providerMaxBodyBytes+1))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("河马短剧备用搜索 HTTP %d", resp.StatusCode)
	}
	var parsed struct {
		RetCode int `json:"retCode"`
		Data    struct {
			BookList []hemaBook `json:"bookList"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, errors.New("河马短剧备用搜索返回了无效数据")
	}
	if parsed.RetCode != 0 || len(parsed.Data.BookList) == 0 {
		return nil, errors.New("河马短剧备用搜索没有命中剧集")
	}
	return parsed.Data.BookList, nil
}

func (d *Downloader) hongguoFallbackHemaSearch(ctx context.Context, keyword string) ([]Drama, error) {
	books, err := d.hemaSearchBooks(ctx, keyword)
	if err != nil {
		return nil, err
	}
	dramas := make([]Drama, 0, len(books))
	for _, book := range books {
		if book.BookID == "" || book.BookName == "" {
			continue
		}
		drama := Drama{
			ID:           book.BookID,
			Source:       sourceHongguo,
			SourceID:     book.BookID,
			Title:        book.BookName,
			Name:         book.BookName,
			TotalEpisode: book.TotalChapterNum,
			Intro:        book.StatusDesc,
		}
		if strings.TrimSpace(book.CoverWap) != "" {
			drama.Cover = strings.TrimSpace(book.CoverWap)
		}
		dramas = append(dramas, drama)
	}
	return dramas, nil
}

func (d *Downloader) hemaPageProps(ctx context.Context, path string) (map[string]any, error) {
	body, err := d.fetchProviderText(ctx, hemaBaseURL+path, hemaBaseURL+"/")
	if err != nil {
		return nil, err
	}
	raw := hemaNextDataRegex.FindStringSubmatch(body)
	if len(raw) < 2 {
		return nil, errors.New("河马短剧页面缺少 __NEXT_DATA__ 数据")
	}
	var page struct {
		Props struct {
			PageProps map[string]any `json:"pageProps"`
		} `json:"props"`
	}
	if err := json.Unmarshal([]byte(raw[1]), &page); err != nil {
		return nil, errors.New("河马短剧 __NEXT_DATA__ 解析失败")
	}
	return page.Props.PageProps, nil
}

func (d *Downloader) hemaChapters(ctx context.Context, bookID string) ([]hemaChapter, error) {
	if !hongguoNumericID.MatchString(bookID) {
		return nil, errors.New("河马短剧剧集 ID 无效")
	}
	pageProps, err := d.hemaPageProps(ctx, "/episode/"+bookID)
	if err != nil {
		return nil, err
	}
	rawList, ok := pageProps["chapterList"].([]any)
	if !ok || len(rawList) == 0 {
		return nil, errors.New("河马短剧该剧集没有播放目录")
	}
	chapters := make([]hemaChapter, 0, len(rawList))
	for _, item := range rawList {
		m, ok := item.(map[string]any)
		if !ok {
			continue
		}
		data, err := json.Marshal(m)
		if err != nil {
			continue
		}
		var chapter hemaChapter
		if err := json.Unmarshal(data, &chapter); err != nil {
			continue
		}
		if firstNonEmpty(chapter.MP4720p, chapter.MP4, chapter.M3U8720p, chapter.M3U8) == "" {
			continue
		}
		chapters = append(chapters, chapter)
	}
	return chapters, nil
}

func pickHemaBook(books []hemaBook, query string) *hemaBook {
	var fallback *hemaBook
	for index := range books {
		book := books[index]
		normalized := normalizeHongguoFallbackText(book.BookName)
		q := normalizeHongguoFallbackText(query)
		if normalized != "" && normalized == q {
			return &book
		}
		if fallback == nil && hongguoFallbackTitleMatches(query, book.BookName) {
			fallback = &book
		}
	}
	return fallback
}

func pickHemaChapter(chapters []hemaChapter, index int, chapterTitle string) (hemaChapter, bool) {
	if index > 0 {
		for _, chapter := range chapters {
			if chapter.ChapterIndex == index {
				return chapter, true
			}
		}
	}
	if chapterTitle != "" {
		target := normalizeHongguoFallbackText(chapterTitle)
		for _, chapter := range chapters {
			if target != "" && normalizeHongguoFallbackText(chapter.ChapterName) == target {
				return chapter, true
			}
		}
	}
	if index > 0 && index <= len(chapters) {
		return chapters[index-1], true
	}
	return hemaChapter{}, false
}

func hemaChapterMedia(chapter hemaChapter) providerMedia {
	mediaURL := firstNonEmpty(chapter.MP4720p, chapter.MP4, chapter.M3U8720p, chapter.M3U8)
	quality := 720
	if strings.Contains(mediaURL, "720p") || strings.Contains(mediaURL, "mp4720p") {
		quality = 720
	} else if strings.Contains(mediaURL, "1080p") {
		quality = 1080
	} else {
		quality = 480
	}
	media := providerMedia{URL: mediaURL, Referer: hemaBaseURL + "/", Quality: quality}
	if strings.Contains(mediaURL, ".m3u8") {
		media.MimeType = "application/x-mpegURL"
	} else {
		media.MimeType = "video/mp4"
	}
	return media
}

func (d *Downloader) xifanFallbackPlayback(ctx context.Context, title string, index int) (providerMedia, error) {
	searchBody, err := d.fetchProviderText(ctx, xifanAPIBase+"/dramas?keyword="+url.QueryEscape(title), xifanSiteURL+"/")
	if err != nil {
		return providerMedia{}, err
	}
	var payload struct {
		Data struct {
			List  []map[string]any `json:"list"`
			Items []map[string]any `json:"items"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(searchBody), &payload); err != nil {
		return providerMedia{}, errors.New("西饭短剧备用搜索返回了无效数据")
	}
	items := payload.Data.List
	if len(items) == 0 {
		items = payload.Data.Items
	}
	dramaID := ""
	for _, item := range items {
		if hongguoFallbackTitleMatches(title, mapString(item, "name", "title", "dramaName")) {
			dramaID = mapString(item, "id", "dramaId", "_id")
			break
		}
	}
	if dramaID == "" && len(items) > 0 {
		dramaID = mapString(items[0], "id", "dramaId", "_id")
	}
	if dramaID == "" {
		return providerMedia{}, errors.New("西饭短剧备用搜索没有命中剧集")
	}
	watchBody, err := d.fetchProviderText(ctx, xifanAPIBase+"/dramas/"+dramaID+"/watch?index="+strconv.Itoa(max(index, 1)), xifanSiteURL+"/")
	if err != nil {
		return providerMedia{}, err
	}
	mediaURL := ""
	if m := fallbackHTTPMediaRegex.FindString(watchBody); m != "" {
		mediaURL = m
	}
	if mediaURL == "" {
		return providerMedia{}, errors.New("西饭短剧备用接口没有返回播放地址")
	}
	media := providerMedia{URL: mediaURL, Referer: xifanSiteURL + "/"}
	if strings.Contains(mediaURL, ".m3u8") {
		media.MimeType = "application/x-mpegURL"
	} else {
		media.MimeType = "video/mp4"
	}
	return media, nil
}

func (d *Downloader) hongguoFallbackPlayback(ctx context.Context, task Task) (providerMedia, error) {
	title := strings.TrimSpace(task.DramaTitle)
	if title == "" {
		return providerMedia{}, errors.New("红果备用播放缺少剧集名称")
	}
	books, hemaErr := d.hemaSearchBooks(ctx, title)
	if hemaErr == nil {
		if book := pickHemaBook(books, title); book != nil {
			chapters, chapterErr := d.hemaChapters(ctx, book.BookID)
			if chapterErr == nil {
				if chapter, ok := pickHemaChapter(chapters, task.Index, task.Chapter.Title); ok {
					return hemaChapterMedia(chapter), nil
				}
			}
		}
	}
	if media, xifanErr := d.xifanFallbackPlayback(ctx, title, task.Index); xifanErr == nil {
		return media, nil
	}
	if hemaErr != nil {
		return providerMedia{}, hemaErr
	}
	return providerMedia{}, errors.New("红果备用播放未能取得该集播放地址")
}

func (d *Downloader) hongguoFallbackDetail(ctx context.Context, sourceID string) (string, []Chapter, error) {
	if !hongguoNumericID.MatchString(sourceID) {
		return "", nil, errors.New("红果备用详情缺少有效的剧集 ID")
	}
	chapters, err := d.hemaChapters(ctx, sourceID)
	if err != nil {
		return "", nil, err
	}
	title := ""
	out := make([]Chapter, 0, len(chapters))
	for _, chapter := range chapters {
		mediaURL := firstNonEmpty(chapter.MP4720p, chapter.MP4, chapter.M3U8720p, chapter.M3U8)
		out = append(out, Chapter{
			ID:         firstNonEmpty(chapter.ChapterID, strconv.Itoa(chapter.ChapterIndex)),
			Title:      chapter.ChapterName,
			VideoURL:   mediaURL,
			Referer:    hemaBaseURL + "/",
			Source:     sourceHongguo,
		})
		if title == "" {
			title = strings.TrimSpace(strings.TrimSuffix(chapter.ChapterName, "集"))
		}
	}
	return firstNonEmpty(title, sourceID), out, nil
}
'''
pathlib.Path('native/core/provider_hongguo_fallback.go').write_text(fallback, encoding='utf-8', newline='\n')

adapter_path = pathlib.Path('native/core/provider_adapter_hongguo.go')
s = adapter_path.read_text(encoding='utf-8')

old_search = '''			entry, err := engine.downloader.searchHongguoDramas(ctx, query)
			if len(entry.Dramas) == 0 {
				if cached := engine.hongguoCatalogSearchMatches(query); len(cached) > 0 {
					entry.Dramas = cached
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果综合搜索接口不可用，已改用本地剧库缓存名称匹配")
				}
			}'''
new_search = '''			entry, err := engine.downloader.searchHongguoDramas(ctx, query)
			if len(entry.Dramas) == 0 {
				if cached := engine.hongguoCatalogSearchMatches(query); len(cached) > 0 {
					entry.Dramas = cached
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果综合搜索接口不可用，已改用本地剧库缓存名称匹配")
				}
			}
			if len(entry.Dramas) == 0 {
				if fallback, ferr := engine.downloader.hongguoFallbackHemaSearch(ctx, query); ferr == nil && len(fallback) > 0 {
					entry.Dramas = fallback
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果搜索不可用，已改用河马短剧备用搜索按名称匹配")
				}
			}'''
assert s.count(old_search) == 1, 'search anchor'
s = s.replace(old_search, new_search)

old_detail = '''		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			title, chapters, err := downloader.fetchHongguoChapters(ctx, sourceID)
			return title, Drama{}, chapters, err
		},'''
new_detail = '''		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			title, chapters, err := downloader.fetchHongguoChapters(ctx, sourceID)
			if err == nil {
				return title, Drama{}, chapters, nil
			}
			if fallbackTitle, fallbackChapters, ferr := downloader.hongguoFallbackDetail(ctx, sourceID); ferr == nil && len(fallbackChapters) > 0 {
				return fallbackTitle, Drama{}, fallbackChapters, nil
			}
			return title, Drama{}, chapters, err
		},'''
assert s.count(old_detail) == 1, 'detail anchor'
s = s.replace(old_detail, new_detail)

old_play = '''			if strings.HasPrefix(task.Chapter.VideoURL, "hongguo-cenc://") {
				return downloader.resolveHongguoMedia(ctx, task)
			}'''
new_play = '''			if strings.HasPrefix(task.Chapter.VideoURL, "hongguo-cenc://") {
				media, err := downloader.resolveHongguoMedia(ctx, task)
				if err == nil {
					return media, nil
				}
				if fallback, ferr := downloader.hongguoFallbackPlayback(ctx, task); ferr == nil {
					return fallback, nil
				}
				return providerMedia{}, err
			}'''
assert s.count(old_play) == 1, 'playback anchor'
s = s.replace(old_play, new_play)
adapter_path.write_text(s, encoding='utf-8', newline='\n')

test = r'''package core

import (
	"context"
	"testing"
)

func TestNormalizeHongguoFallbackText(t *testing.T) {
	if normalizeHongguoFallbackText("一纸休书后，我手握空间带娘家致富！") != normalizeHongguoFallbackText("一纸休书后我手握空间带娘家致富") {
		t.Fatal("标点与空白应被忽略")
	}
	if hongguoFallbackTitleMatches("一纸休书后，我手握空间带娘家致富", "一纸休书后我手握空间带娘家致富短剧") != true {
		t.Fatal("子串匹配应命中")
	}
	if hongguoFallbackTitleMatches("无关剧名", "一纸休书后") != false {
		t.Fatal("不相关名称不应命中")
	}
}

func TestPickHemaBookPrefersExactMatch(t *testing.T) {
	books := []hemaBook{
		{BookID: "1", BookName: "近似剧名甲"},
		{BookID: "2", BookName: "一纸休书后我手握空间带娘家致富"},
	}
	book := pickHemaBook(books, "一纸休书后，我手握空间带娘家致富")
	if book == nil || book.BookID != "2" {
		t.Fatalf("应选中完全匹配剧集，得到 %+v", book)
	}
}

func TestPickHemaChapterByIndexThenTitle(t *testing.T) {
	chapters := []hemaChapter{
		{ChapterIndex: 1, ChapterName: "第一集"},
		{ChapterIndex: 3, ChapterName: "第三集"},
	}
	if chapter, ok := pickHemaChapter(chapters, 3, ""); !ok || chapter.ChapterName != "第三集" {
		t.Fatal("应按集数序号选中第三集")
	}
	if chapter, ok := pickHemaChapter(chapters, 99, "第三集"); !ok || chapter.ChapterIndex != 3 {
		t.Fatal("序号未命中时应按集名匹配")
	}
	if _, ok := pickHemaChapter(chapters, 99, "不存在的集"); ok {
		t.Fatal("无匹配时应返回失败")
	}
}

func TestHemaChapterMediaPrefers720pMP4(t *testing.T) {
	chapter := hemaChapter{MP4: "https://cdn/a.mp4", MP4720p: "https://cdn/a.720p.narrowv3.mp4", M3U8: "https://cdn/a.m3u8"}
	media := hemaChapterMedia(chapter)
	if media.URL != "https://cdn/a.720p.narrowv3.mp4" || media.MimeType != "video/mp4" || media.Referer != hemaBaseURL+"/" {
		t.Fatalf("应优先 720p MP4 直連，得到 %+v", media)
	}
}

func TestXifanFallbackExtractsMediaURL(t *testing.T) {
	body := `{"data":{"list":[{"id":"77","name":"一纸休书后"}]},"watch":{"url":"https://cdn.xifan.com/v/77/1.mp4"}}`
	var payload struct {
		Data struct {
			List []map[string]any `json:"list"`
		} `json:"data"`
	}
	if err := jsonUnmarshalForTest([]byte(body), &payload); err != nil {
		t.Fatal(err)
	}
	if m := fallbackHTTPMediaRegex.FindString(body); m != "https://cdn.xifan.com/v/77/1.mp4" {
		t.Fatalf("应提取第一个媒体地址，得到 %q", m)
	}
}

func jsonUnmarshalForTest(b []byte, v any) error {
	return json.Unmarshal(b, v)
}
'''
test = test.replace('jsonUnmarshalForTest', 'json.Unmarshal')
test = test.replace('import (\n\t"context"\n\t"testing"\n)', 'import (\n\t"context"\n\t"encoding/json"\n\t"testing"\n)')
test = test.replace('func jsonUnmarshalForTest(b []byte, v any) error {\n\treturn json.Unmarshal(b, v)\n}\n', '')
pathlib.Path('native/core/provider_hongguo_fallback_test.go').write_text(test, encoding='utf-8', newline='\n')
print('written')
