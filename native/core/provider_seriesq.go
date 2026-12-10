package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
)

var reSeriesQDetail = regexp.MustCompile(`^/(?:detail/(\d+)\.html|((?:tv-[a-z]+)/(\d+))/)$`)
var reSeriesQEpisode = regexp.MustCompile(`^/(?:vodplay/(\d+)|((?:tv-[a-z]+)/(\d+)))/([a-zA-Z0-9_-]+)\.html$`)
var reSeriesQID = regexp.MustCompile(`^(?:\d+|tv-[a-z]+/\d+)$`)
var reSeriesQTitle = regexp.MustCompile(`(?is)<div\b[^>]*class=["'][^"']*\btitle\b[^"']*["'][^>]*>(.*?)</div>`)
var reSeriesQBackground = regexp.MustCompile(`(?i)background-image:\s*url\(["']?([^"')]+)`)
var reSeriesQImage = regexp.MustCompile(`(?is)<img\b[^>]*>`)

func newSeriesQAdapter(source string) nativeProviderAdapter {
	return nativeProviderAdapter{
		singlePageCatalog: true,
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			result := []nativeCategory{{ID: "tw", Name: "台劇"}, {ID: "cn", Name: "陸劇"}, {ID: "kr", Name: "韓劇"}, {ID: "jp", Name: "日劇"}}
			if source == sourceDramasQ {
				result = append(result, nativeCategory{ID: "us", Name: "美劇"})
			}
			return result, nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if page > 1 {
				return nativeProviderCatalogPage{Items: []Drama{}}, nil
			}
			route := "/"
			if category != "" {
				if !validNativeCategory(source, category) {
					return nativeProviderCatalogPage{}, errors.New("劇集分類無效")
				}
				route = "/tv-" + category + "/"
				if source == sourceDramasQ {
					route = "/type-tv/" + category + "/"
				}
			}
			address := engine.downloader.providerBaseURL(source) + route
			body, err := engine.downloader.fetchProviderText(ctx, address, address)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseSeriesQCatalog(source, body, address)
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("劇集目錄未回傳可辨識資料")
			}
			return nativeProviderCatalogPage{Items: items}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			if !reSeriesQID.MatchString(id) || source == sourceDramasQ && strings.Contains(id, "/") || source == sourceChinaQ && !strings.Contains(id, "/") {
				return "", Drama{}, nil, errors.New("劇集識別碼無效")
			}
			base := d.providerBaseURL(source)
			route := "/" + id + "/"
			if source == sourceDramasQ {
				route = "/detail/" + id + ".html"
			}
			address := base + route
			body, err := d.fetchProviderText(ctx, address, base+"/")
			if err != nil {
				return "", Drama{}, nil, err
			}
			drama := huangguoDetailMetadata(body, address, source, id)
			if nativeNormalize(drama).Cover == "" {
				drama.Cover = seriesDetailCover(body, address, source, id)
			}
			var chapters []Chapter
			seen := map[string]bool{}
			for _, link := range reMvffmAnchor.FindAllStringSubmatch(body, -1) {
				href := resolveProviderURL(address, extractAttr("<a "+link[1]+">", "href"))
				parsed, err := url.Parse(href)
				if err != nil || parsed.Host != mustSeriesQHost(address) {
					continue
				}
				match := reSeriesQEpisode.FindStringSubmatch(parsed.Path)
				if len(match) == 0 || firstNonEmpty(match[1], match[2]) != id || seen[parsed.Path] {
					continue
				}
				seen[parsed.Path] = true
				title := cleanText(link[2])
				number := seriesQEpisodeNumber(title, match[4])
				chapters = append(chapters, Chapter{ID: providerChapterID(source, id, match[4]), Source: source, Title: title, PageURL: href, Referer: address, CurrentEpisode: json.RawMessage(strconv.Itoa(number))})
			}
			sort.SliceStable(chapters, func(i, j int) bool {
				left, right := chapterEpisodeNumber(chapters[i], 0), chapterEpisodeNumber(chapters[j], 0)
				if left > 0 && right > 0 && left != right {
					return left < right
				}
				if (left > 0) != (right > 0) {
					return left > 0
				}
				return seriesQNaturalKey(chapters[i].ID) < seriesQNaturalKey(chapters[j].ID)
			})
			if len(chapters) == 0 {
				return "", drama, nil, errors.New("劇集暫無可播放分集")
			}
			maximum := 0
			for _, chapter := range chapters {
				if number := chapterEpisodeNumber(chapter, 0); number > maximum {
					maximum = number
				}
			}
			for i := range chapters {
				if chapterEpisodeNumber(chapters[i], 0) == 0 {
					maximum++
					chapters[i].CurrentEpisode = rawEpisode(maximum)
				}
			}
			drama.EpisodeCount = len(chapters)
			return drama.DisplayTitle(), drama, chapters, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			base := d.providerBaseURL(source)
			parsed, err := url.Parse(task.Chapter.PageURL)
			if err != nil || parsed.Host != mustSeriesQHost(base) {
				return providerMedia{}, errors.New("劇集播放頁無效")
			}
			match := reSeriesQEpisode.FindStringSubmatch(parsed.Path)
			if len(match) == 0 {
				return providerMedia{}, errors.New("劇集分集編號無效")
			}
			prefix := "/drq/"
			id := match[1]
			if source == sourceChinaQ {
				prefix = "/qplays/"
				id = match[3]
			}
			if id == "" {
				return providerMedia{}, errors.New("劇集播放來源不符")
			}
			body, err := d.fetchProviderText(ctx, base+prefix+id+"/"+match[4], task.Chapter.PageURL)
			if err != nil {
				return providerMedia{}, err
			}
			var data struct {
				Plays []struct {
					Data string `json:"v_data"`
					Play string `json:"play_data"`
				} `json:"video_plays"`
			}
			if json.Unmarshal([]byte(body), &data) != nil {
				return providerMedia{}, errors.New("劇集播放資料格式無效")
			}
			var routes []providerMedia
			seen := map[string]bool{}
			for _, row := range data.Plays {
				address := firstNonEmpty(row.Data, row.Play)
				if isProviderHTTPMediaURL(address) && !seen[address] {
					seen[address] = true
					routes = append(routes, providerMedia{URL: address, Referer: task.Chapter.PageURL})
				}
			}
			if len(routes) == 0 {
				return providerMedia{}, errors.New("站源未提供可用播放線路")
			}
			media := routes[0]
			media.Variants = routes[1:]
			return media, nil
		},
	}
}

func mustSeriesQHost(address string) string {
	parsed, err := url.Parse(address)
	if err != nil {
		return ""
	}
	return parsed.Host
}

func parseSeriesQCatalog(source, body, address string) []Drama {
	var items []Drama
	indices := map[string]int{}
	covers := map[string]string{}
	for _, link := range reMvffmAnchor.FindAllStringSubmatch(body, -1) {
		href := resolveProviderURL(address, extractAttr("<a "+link[1]+">", "href"))
		parsed, err := url.Parse(href)
		if err != nil || parsed.Host != mustSeriesQHost(address) {
			continue
		}
		match := reSeriesQDetail.FindStringSubmatch(parsed.Path)
		if len(match) == 0 {
			continue
		}
		id := firstNonEmpty(match[1], match[2])
		if source == sourceDramasQ && match[1] == "" || source == sourceChinaQ && match[2] == "" {
			continue
		}
		if cover := seriesMarkupCover(link[0], address); cover != "" {
			covers[id] = cover
		}
		if index, found := indices[id]; found {
			if coverPathFromAny(items[index].Cover) == "" {
				items[index].Cover = covers[id]
			}
			continue
		}
		title := ""
		if m := reSeriesQTitle.FindStringSubmatch(link[2]); len(m) > 1 {
			title = cleanText(m[1])
		}
		if title == "" {
			title = cleanText(link[2])
		}
		if title == "" {
			continue
		}
		indices[id] = len(items)
		items = append(items, Drama{ID: providerDramaID(source, id), Source: source, SourceID: id, Title: title, Name: title, Cover: covers[id], CategoryName: "劇集"})
	}
	return items
}

func seriesQEpisodeNumber(title, token string) int {
	if number := episodeIndex(title, 0); number > 0 {
		return number
	}
	match := reSeriesQNumber.FindStringSubmatch(token)
	if len(match) == 0 {
		return 0
	}
	number, err := strconv.Atoi(match[1])
	if err == nil && number > 0 {
		return number
	}
	return 0
}

var reSeriesQDigits = regexp.MustCompile(`\d+`)
var reSeriesQNumber = regexp.MustCompile(`(?i)^(?:ep(?:isode)?|e|p)?([0-9]+)$`)

func seriesQNaturalKey(value string) string {
	return reSeriesQDigits.ReplaceAllStringFunc(value, func(digits string) string {
		if len(digits) < 20 {
			return strings.Repeat("0", 20-len(digits)) + digits
		}
		return digits
	})
}
