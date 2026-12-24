package core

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
