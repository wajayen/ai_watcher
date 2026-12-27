package core

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

const gimyaiBaseURL = "https://gimyai.tw"

var (
	reGimyaiCard       = regexp.MustCompile(`(?is)<(?:article|a)\b[^>]*class=["'][^"']*\bposter\b[^"']*["'][^>]*>(.*?)</(?:article|a)>`)
	reGimyaiDetailLink = regexp.MustCompile(`(?is)<a\b[^>]*href=["'][^"']*/detail/(\d+)\.html[^"']*["']`)
	reGimyaiTitle      = regexp.MustCompile(`(?is)<h3\b[^>]*class=["'][^"']*\bposter__title\b[^"']*["'][^>]*>(.*?)</h3>`)
	reGimyaiMeta       = regexp.MustCompile(`(?is)<p\b[^>]*class=["'][^"']*\bposter__meta\b[^"']*["'][^>]*>(.*?)</p>`)
	reGimyaiStatus     = regexp.MustCompile(`(?is)<span\b[^>]*class=["'][^"']*\bposter__status\b[^"']*["'][^>]*>(.*?)</span>`)
	reGimyaiGenreLink  = regexp.MustCompile(`(?is)<a\b[^>]*href=["']/genre/(\d+)\.html["'][^>]*>(.*?)</a>`)
	reGimyaiRouteBlock = regexp.MustCompile(`(?is)<(?:div|h3)\b[^>]*class=["'][^"']*\broute-title\b[^"']*["'][^>]*>(.*?)</(?:div|h3)>\s*<div\b[^>]*class=["'][^"']*\beps\b[^"']*["'][^>]*>(.*?)</div>`)
	reGimyaiEpLink     = regexp.MustCompile(`(?is)<a\b[^>]*href=["'](/play/([^"'/?#]+)\.html)["'][^>]*>(.*?)</a>`)
	reGimyaiPlayerData = regexp.MustCompile(`(?is)var\s+player_aaaa\s*=\s*(\{.*?\})\s*;?\s*(?:var\s+player_data\s*=|</script>)`)
	reGimyaiCrumbGenre = regexp.MustCompile(`(?is)<nav\b[^>]*class=["'][^"']*\bcrumb\b[^"']*["'][^>]*>(.*?)</nav>`)
)

func (d *Downloader) fetchGimyaiCategories(ctx context.Context) ([]nativeCategory, error) {
	base := d.providerBaseURL(sourceGimyai)
	pageURL := base + "/genre/1.html"
	body, err := d.fetchProviderText(ctx, pageURL, base+"/")
	if err != nil {
		return nil, err
	}
	return parseGimyaiMovieCategories(body), nil
}

func parseGimyaiMovieCategories(body string) []nativeCategory {
	allowed := map[string]bool{
		"11": true, "6": true, "9": true, "7": true,
		"10": true, "8": true, "12": true, "24": true,
	}
	seen := map[string]bool{}
	var out []nativeCategory
	for _, match := range reGimyaiGenreLink.FindAllStringSubmatch(body, -1) {
		id := strings.TrimSpace(match[1])
		name := cleanText(match[2])
		if !allowed[id] || name == "" || seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, nativeCategory{ID: id, Name: name})
	}
	if len(out) == 0 {
		return []nativeCategory{
			{ID: "11", Name: "劇情片"},
			{ID: "6", Name: "動作片"},
			{ID: "9", Name: "科幻片"},
			{ID: "7", Name: "喜劇片"},
			{ID: "10", Name: "恐怖片"},
			{ID: "8", Name: "愛情片"},
			{ID: "12", Name: "戰爭片"},
			{ID: "24", Name: "動畫電影"},
		}
	}
	return out
}

func (d *Downloader) fetchGimyaiCatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	if page < 1 {
		page = 1
	}
	genreID := strings.TrimSpace(category)
	if genreID == "" {
		genreID = "1"
	}
	if !validNativeCategory(sourceGimyai, genreID) {
		return nil, false, errors.New("站源分類無效")
	}
	base := d.providerBaseURL(sourceGimyai)
	pageURL := fmt.Sprintf("%s/genre/%s.html", base, genreID)
	if page > 1 {
		pageURL = fmt.Sprintf("%s/genre/%s-%d.html", base, genreID, page)
	}
	body, err := d.fetchProviderText(ctx, pageURL, base+"/")
	if err != nil {
		return nil, false, err
	}
	items := parseGimyaiCards(body, pageURL)
	nextToken := fmt.Sprintf("/genre/%s-%d.html", genreID, page+1)
	hasMore := strings.Contains(body, nextToken) || strings.Contains(body, `rel="next"`)
	return items, hasMore, nil
}

func parseGimyaiCards(rawHTML, pageURL string) []Drama {
	seen := map[string]bool{}
	var out []Drama
	for _, match := range reGimyaiCard.FindAllStringSubmatch(rawHTML, -1) {
		block := match[1]
		detail := reGimyaiDetailLink.FindStringSubmatch(match[0])
		sourceID := ""
		if len(detail) > 1 {
			sourceID = strings.TrimSpace(detail[1])
		}
		if sourceID == "" || seen[sourceID] {
			continue
		}
		seen[sourceID] = true
		title := ""
		if t := reGimyaiTitle.FindStringSubmatch(block); len(t) > 1 {
			title = cleanText(t[1])
		}
		if title == "" {
			title = cleanText(extractClosestAttr(block, 0, len(block), "alt", "title"))
		}
		if title == "" {
			continue
		}
		cover := resolveProviderURL(pageURL, extractClosestAttr(block, 0, len(block), "data-src", "data-original", "src"))
		remark := ""
		if st := reGimyaiStatus.FindStringSubmatch(block); len(st) > 1 {
			remark = cleanText(st[1])
		}
		meta := ""
		if mt := reGimyaiMeta.FindStringSubmatch(block); len(mt) > 1 {
			meta = cleanText(mt[1])
		}
		out = append(out, Drama{
			ID:           providerDramaID(sourceGimyai, sourceID),
			Source:       sourceGimyai,
			SourceID:     sourceID,
			Title:        title,
			Name:         title,
			Desc:         meta,
			Intro:        meta,
			Cover:        cover,
			CoverURL:     cover,
			CategoryName: "電影",
			ChannelName:  "Gimy 劇迷",
			Remark:       remark,
		})
	}
	return out
}

func (d *Downloader) fetchGimyaiDetail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	sourceID = cleanID(sourceID)
	if sourceID == "" {
		return Drama{}, nil, errors.New("無效的影片編號")
	}
	base := d.providerBaseURL(sourceGimyai)
	detailURL := fmt.Sprintf("%s/detail/%s.html", base, sourceID)
	body, err := d.fetchProviderText(ctx, detailURL, base+"/")
	if err != nil {
		return Drama{}, nil, err
	}
	drama := huangguoDetailMetadata(body, detailURL, sourceGimyai, sourceID)
	drama.ChannelName = "Gimy 劇迷"
	if crumb := reGimyaiCrumbGenre.FindStringSubmatch(body); len(crumb) > 1 {
		var tags []string
		for _, g := range reGimyaiGenreLink.FindAllStringSubmatch(crumb[1], -1) {
			if name := cleanText(g[2]); name != "" {
				tags = append(tags, name)
			}
		}
		if len(tags) > 0 {
			drama.Tags = tags
			drama.CategoryName = tags[len(tags)-1]
		}
	}
	if drama.CategoryName == "" {
		drama.CategoryName = "電影"
	}

	var chapters []Chapter
	seen := map[string]bool{}
	routes := reGimyaiRouteBlock.FindAllStringSubmatch(body, -1)
	multiRoute := len(routes) > 1
	for _, route := range routes {
		routeName := cleanText(route[1])
		for _, ep := range reGimyaiEpLink.FindAllStringSubmatch(route[2], -1) {
			playPath := ep[1]
			playKey := cleanID(ep[2])
			if playKey == "" || seen[playKey] {
				continue
			}
			seen[playKey] = true
			epTitle := cleanText(ep[3])
			if isMovieCategory(drama.CategoryName) {
				epTitle = movieStreamTitle(len(chapters)+1, routeName)
			} else {
				if epTitle == "" {
					epTitle = fmt.Sprintf("第%d集", len(chapters)+1)
				}
				if multiRoute && routeName != "" {
					epTitle = routeName + " · " + epTitle
				}
			}
			idx := len(chapters) + 1
			chapters = append(chapters, Chapter{
				ID:             providerChapterID(sourceGimyai, sourceID, playKey),
				Source:         sourceGimyai,
				Title:          epTitle,
				VideoURL:       "gimyai-play://" + playKey,
				PageURL:        resolveProviderURL(detailURL, playPath),
				Referer:        detailURL,
				CurrentEpisode: rawEpisode(idx),
			})
		}
	}
	if len(chapters) == 0 {
		for _, ep := range reGimyaiEpLink.FindAllStringSubmatch(body, -1) {
			playPath := ep[1]
			playKey := cleanID(ep[2])
			if playKey == "" || seen[playKey] {
				continue
			}
			seen[playKey] = true
			epTitle := cleanText(ep[3])
			if isMovieCategory(drama.CategoryName) {
				epTitle = movieStreamTitle(len(chapters)+1, "")
			} else if epTitle == "" {
				epTitle = fmt.Sprintf("第%d集", len(chapters)+1)
			}
			idx := len(chapters) + 1
			chapters = append(chapters, Chapter{
				ID:             providerChapterID(sourceGimyai, sourceID, playKey),
				Source:         sourceGimyai,
				Title:          epTitle,
				VideoURL:       "gimyai-play://" + playKey,
				PageURL:        resolveProviderURL(detailURL, playPath),
				Referer:        detailURL,
				CurrentEpisode: rawEpisode(idx),
			})
		}
	}
	if len(chapters) == 0 {
		return drama, nil, errMovieNoPlaybackRoute
	}
	drama.EpisodeCount = len(chapters)
	return drama, chapters, nil
}

func (d *Downloader) resolveGimyaiMedia(ctx context.Context, task Task) (providerMedia, error) {
	base := d.providerBaseURL(sourceGimyai)
	pageURL := strings.TrimSpace(task.Chapter.PageURL)
	if pageURL == "" {
		if key := strings.TrimPrefix(task.Chapter.VideoURL, "gimyai-play://"); key != "" && key != task.Chapter.VideoURL {
			pageURL = fmt.Sprintf("%s/play/%s.html", base, key)
		}
	}
	if pageURL == "" {
		return providerMedia{}, errors.New("缺少播放頁面連結")
	}
	referer := firstNonEmpty(task.Chapter.Referer, base+"/")
	body, err := d.fetchProviderText(ctx, pageURL, referer)
	if err != nil {
		return providerMedia{}, err
	}
	streamURL := parseGimyaiPlayerURL(body, pageURL)
	if !isProviderHTTPMediaURL(streamURL) {
		return providerMedia{}, errMovieInvalidPlaybackAddress
	}
	return providerMedia{URL: streamURL, Referer: base + "/"}, nil
}

func parseGimyaiPlayerURL(rawHTML, pageURL string) string {
	if match := reGimyaiPlayerData.FindStringSubmatch(rawHTML); len(match) > 1 {
		var payload struct {
			URL     string `json:"url"`
			Encrypt int    `json:"encrypt"`
		}
		if json.Unmarshal([]byte(match[1]), &payload) == nil {
			raw := strings.TrimSpace(payload.URL)
			switch payload.Encrypt {
			case 1:
				if decoded, err := url.QueryUnescape(raw); err == nil {
					raw = decoded
				}
			case 2:
				if bytes, err := base64.StdEncoding.DecodeString(raw); err == nil {
					if decoded, err := url.QueryUnescape(string(bytes)); err == nil {
						raw = decoded
					} else {
						raw = string(bytes)
					}
				}
			}
			if raw = strings.TrimSpace(html.UnescapeString(raw)); raw != "" {
				return resolveProviderURL(pageURL, raw)
			}
		}
	}
	if match := reMediaFieldValue.FindStringSubmatch(rawHTML); len(match) > 1 {
		return resolveProviderURL(pageURL, strings.ReplaceAll(match[1], `\/`, `/`))
	}
	return ""
}

func validGimyaiCategory(category string) bool {
	id, err := strconv.Atoi(category)
	return err == nil && id > 0
}
