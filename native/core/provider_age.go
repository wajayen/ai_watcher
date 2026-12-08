package core

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"

	"golang.org/x/net/html"
)

const sourceAGE = "agedm"
const ageBaseURL = "https://www.agedm.io"

var reAGEID = regexp.MustCompile(`^\d{1,12}$`)
var reAGEDetail = regexp.MustCompile(`^/detail/(\d{1,12})/?$`)
var reAGEPlay = regexp.MustCompile(`^/play/(\d{1,12})/(\d{1,4})/(\d{1,5})/?$`)
var reAGETitle = regexp.MustCompile(`(?is)<h2\b[^>]*class=["'][^"']*video_detail_title[^"']*["'][^>]*>(.*?)</h2>`)

func newAGEAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		disableDownloads: true, disableCasting: true, pagedSearch: true,
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return []nativeCategory{{ID: "latest", Name: "最近更新"}}, nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if page < 1 || page > 10000 || (category != "" && category != "latest") {
				return nativeProviderCatalogPage{}, errors.New("AGE分類或頁碼無效")
			}
			path := "/catalog/all-all-all-all-all-all-time-" + strconv.Itoa(page)
			body, err := engine.downloader.fetchProviderText(ctx, ageBaseURL+path, ageBaseURL+"/")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items, err := parseAGECards(body)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			return nativeProviderCatalogPage{Items: items, HasMore: ageHasNext(body, "/catalog/all-all-all-all-all-all-time-"+strconv.Itoa(page+1), nil)}, nil
		},
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			query = strings.TrimSpace(query)
			if query == "" || len([]rune(query)) > 128 || page < 1 || page > 10000 {
				return nativeProviderSearchPage{}, errors.New("AGE搜尋關鍵字或頁碼無效")
			}
			values := url.Values{"query": {query}, "page": {strconv.Itoa(page)}}
			body, err := engine.downloader.fetchProviderText(ctx, ageBaseURL+"/search?"+values.Encode(), ageBaseURL+"/")
			if err != nil {
				return nativeProviderSearchPage{}, err
			}
			items, err := parseAGECards(body)
			if err != nil {
				return nativeProviderSearchPage{}, err
			}
			return nativeProviderSearchPage{Items: items, HasMore: ageHasNext(body, "/search", url.Values{"query": {query}, "page": {strconv.Itoa(page + 1)}})}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			if !reAGEID.MatchString(id) {
				return "", Drama{}, nil, errors.New("AGE影片識別碼無效")
			}
			address := ageBaseURL + "/detail/" + id
			body, err := d.fetchProviderText(ctx, address, ageBaseURL+"/")
			if err != nil {
				return "", Drama{}, nil, err
			}
			title := extractPageTitle(body)
			if match := reAGETitle.FindStringSubmatch(body); len(match) > 1 {
				title = cleanText(match[1])
			}
			routes := map[string]map[int]Chapter{}
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				target, err := url.Parse(resolveProviderURL(ageBaseURL, extractAttr(opening+">", "href")))
				if err != nil || !ageHost(target.Hostname()) {
					continue
				}
				match := reAGEPlay.FindStringSubmatch(target.Path)
				if len(match) < 4 || match[1] != id {
					continue
				}
				number, _ := strconv.Atoi(match[3])
				label := cleanText(link[1])
				if number < 1 || label == "" {
					continue
				}
				if routes[match[2]] == nil {
					routes[match[2]] = map[int]Chapter{}
				}
				routes[match[2]][number] = Chapter{ID: providerChapterID(sourceAGE, id, match[3]), Source: sourceAGE, Title: label, PageURL: ageBaseURL + target.Path, Referer: address, CurrentEpisode: json.RawMessage(strconv.Itoa(number))}
			}
			keys := make([]string, 0, len(routes))
			for key := range routes {
				keys = append(keys, key)
			}
			sort.Slice(keys, func(i, j int) bool { a, _ := strconv.Atoi(keys[i]); b, _ := strconv.Atoi(keys[j]); return a < b })
			var primary map[int]Chapter
			for _, key := range keys {
				if len(routes[key]) > len(primary) {
					primary = routes[key]
				}
			}
			chapters := make([]Chapter, 0, len(primary))
			for _, chapter := range primary {
				chapters = append(chapters, chapter)
			}
			sort.Slice(chapters, func(i, j int) bool {
				return chapterEpisodeNumber(chapters[i], 0) < chapterEpisodeNumber(chapters[j], 0)
			})
			if len(chapters) == 0 {
				return "", Drama{}, nil, errors.New("AGE暫無可播放分集")
			}
			drama := Drama{ID: providerDramaID(sourceAGE, id), Source: sourceAGE, SourceID: id, Title: title, Name: title, ChannelName: "AGE 動漫", CategoryName: "動漫", Cover: directVideoDetailCover(body, address), EpisodeCount: len(chapters), TotalEpisode: len(chapters)}
			return title, drama, chapters, nil
		},
		playback: func(context.Context, *Downloader, Task) (providerMedia, error) {
			return providerMedia{}, errors.New("AGE播放需要前景網頁解析，請在App內選集播放")
		},
	}
}

func ageHost(host string) bool { return host == "www.agedm.io" || host == "agedm.io" }

func parseAGECards(body string) ([]Drama, error) {
	document, err := html.Parse(strings.NewReader(body))
	if err != nil {
		return nil, err
	}
	var scope *html.Node
	var visit func(*html.Node)
	visit = func(node *html.Node) {
		if scope != nil {
			return
		}
		for _, attr := range node.Attr {
			if node.Type == html.ElementNode && attr.Key == "id" && attr.Val == "cata_video_list" {
				scope = node
				return
			}
		}
		for child := node.FirstChild; child != nil; child = child.NextSibling {
			visit(child)
		}
	}
	visit(document)
	if scope == nil {
		return nil, errors.New("AGE未提供影片列表，請稍後重試")
	}
	var fragment bytes.Buffer
	if html.Render(&fragment, scope) != nil {
		return nil, errors.New("AGE影片列表無法解析")
	}
	items := []Drama{}
	seen := map[string]bool{}
	for _, link := range reDirectVideoLink.FindAllStringSubmatch(fragment.String(), -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		target, err := url.Parse(resolveProviderURL(ageBaseURL, extractAttr(opening+">", "href")))
		if err != nil || !ageHost(target.Hostname()) {
			continue
		}
		match := reAGEDetail.FindStringSubmatch(target.Path)
		title := cleanText(extractAttr(opening+">", "title"))
		if len(match) < 2 || title == "" || seen[match[1]] {
			continue
		}
		cover := ""
		for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {
			cover = providerCoverAddress(extractAttr(image, "data-original", "data-src", "src"), ageBaseURL)
			if cover != "" {
				break
			}
		}
		seen[match[1]] = true
		items = append(items, Drama{ID: providerDramaID(sourceAGE, match[1]), Source: sourceAGE, SourceID: match[1], Title: title, Name: title, Cover: cover, ChannelName: "AGE 動漫", CategoryName: "動漫"})
	}
	return items, nil
}

func ageHasNext(body, path string, query url.Values) bool {
	for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		target, err := url.Parse(resolveProviderURL(ageBaseURL, extractAttr(opening+">", "href")))
		if err != nil || !ageHost(target.Hostname()) || target.Path != path {
			continue
		}
		if query == nil || target.Query().Get("query") == query.Get("query") && target.Query().Get("page") == query.Get("page") {
			return true
		}
	}
	return false
}
