package core

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

const sourceDramaq = "dramaq"
const dramaqBaseURL = "https://tw.dramaq.io"

var (
	reDramaqID         = regexp.MustCompile(`^[a-zA-Z0-9]{1,32}$`)
	reDramaqDetailPath = regexp.MustCompile(`^/vod/detail/([a-zA-Z0-9]{1,32})\.html$`)
	reDramaqPlayPath   = regexp.MustCompile(`^/vod/play/([a-zA-Z0-9]{1,32})-(\d{1,6})-(\d{1,6})\.html$`)
	reDramaqCard       = regexp.MustCompile(`(?is)<article\b[^>]*class=["'][^"']*\bcard\b[^"']*["'][^>]*>(.*?)</article>`)
	reDramaqCardTitle  = regexp.MustCompile(`(?is)<h2\b[^>]*class=["'][^"']*\btitle\b[^"']*["'][^>]*>(.*?)</h2>`)
	reDramaqCardRegion = regexp.MustCompile(`(?is)<span\b[^>]*class=["'][^"']*\bicon-region\b[^"']*["'][^>]*>(.*?)</span>`)
	reDramaqCardEps    = regexp.MustCompile(`(?is)<a\b[^>]*class=["'][^"']*\beps-link\b[^"']*["'][^>]*>(.*?)</a>`)
	reDramaqMetaTag    = regexp.MustCompile(`(?is)<meta\b[^>]*>`)
	reDramaqSourceBlk  = regexp.MustCompile(`(?is)<div\b[^>]*class=["'][^"']*\bsys-source-block\b[^"']*["'][^>]*>(.*?)</div>\s*</div>`)
	reDramaqPlayerBox  = regexp.MustCompile(`(?is)<div\b[^>]*id=["']player-box["'][^>]*>`)
	reDramaqDetailDesc = regexp.MustCompile(`(?is)<div\b[^>]*id=["']vod_content["'][^>]*>(.*?)</div>`)
	reDramaqHeading    = regexp.MustCompile(`(?is)<h1\b[^>]*>(.*?)</h1>`)
)

var dramaqCategories = []nativeCategory{
	{ID: "2", Name: "全部劇集"},
	{ID: "13", Name: "陸劇"},
	{ID: "14", Name: "台劇"},
	{ID: "15", Name: "韓劇"},
	{ID: "35", Name: "日劇"},
	{ID: "34", Name: "港劇"},
	{ID: "36", Name: "泰劇"},
	{ID: "37", Name: "越劇"},
	{ID: "16", Name: "歐美劇"},
	{ID: "33", Name: "海外劇"},
}

type dramaqEpisode struct {
	path   string
	title  string
	sid    int
	nid    int
	number int
}

type dramaqPlayAPIResponse struct {
	Code   int    `json:"code"`
	Msg    string `json:"msg"`
	URL    string `json:"url"`
	Type   string `json:"type"`
	Render string `json:"render"`
}

func validDramaqCategory(category string) bool {
	for _, item := range dramaqCategories {
		if item.ID == category {
			return true
		}
	}
	return false
}

func newDramaqAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		pagedSearch: true,
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return append([]nativeCategory{}, dramaqCategories...), nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if category == "" {
				category = "2"
			}
			if !validDramaqCategory(category) || page < 1 || page > 10000 {
				return nativeProviderCatalogPage{}, errors.New("劇集分類或頁碼無效")
			}
			base := engine.downloader.providerBaseURL(sourceDramaq)
			address := dramaqCatalogURL(base, category, page)
			body, err := engine.downloader.fetchProviderText(ctx, address, base+"/")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseDramaqCards(body, address)
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("DramaQ 目錄未回傳可辨識資料")
			}
			nextPath := dramaqCatalogPath(category, page+1)
			hasMore := strings.Contains(body, nextPath)
			return nativeProviderCatalogPage{Items: items, HasMore: hasMore}, nil
		},
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			query = strings.TrimSpace(query)
			if query == "" || len([]rune(query)) > 128 || page < 1 || page > 10000 {
				return nativeProviderSearchPage{}, errors.New("劇集搜尋關鍵字或頁碼無效")
			}
			base := engine.downloader.providerBaseURL(sourceDramaq)
			escaped := url.PathEscape(query)
			address := base + "/vod/search/" + escaped + "-------------.html"
			if page > 1 {
				address = base + "/vod/search/" + escaped + "----------" + strconv.Itoa(page) + "---.html"
			}
			body, err := engine.downloader.fetchProviderText(ctx, address, base+"/vod/type/2.html")
			if err != nil {
				return nativeProviderSearchPage{}, err
			}
			items := parseDramaqCards(body, address)
			nextToken := "/vod/search/" + escaped + "----------" + strconv.Itoa(page+1) + "---.html"
			hasMore := strings.Contains(body, nextToken)
			return nativeProviderSearchPage{Page: page, Items: items, HasMore: hasMore}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			body, routes, drama, address, err := d.dramaqDetail(ctx, id)
			if err != nil {
				return "", Drama{}, nil, err
			}
			_ = body
			primary := dramaqPrimaryRoute(routes)
			if len(primary) == 0 {
				return "", drama, nil, errors.New("DramaQ 暫無可播放分集")
			}
			chapters := make([]Chapter, 0, len(primary))
			base := d.providerBaseURL(sourceDramaq)
			for _, ep := range primary {
				chapters = append(chapters, Chapter{
					ID:             providerChapterID(sourceDramaq, id, strconv.Itoa(ep.number)),
					Source:         sourceDramaq,
					Title:          ep.title,
					PageURL:        base + ep.path,
					Referer:        address,
					CurrentEpisode: rawEpisode(ep.number),
				})
			}
			drama.EpisodeCount = len(chapters)
			drama.TotalEpisode = len(chapters)
			return drama.DisplayTitle(), drama, chapters, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			return d.resolveDramaqPlayback(ctx, task)
		},
	}
}

func dramaqCatalogPath(category string, page int) string {
	if category == "2" {
		if page <= 1 {
			return "/vod/type/2.html"
		}
		return "/vod/type/2-" + strconv.Itoa(page) + ".html"
	}
	if page <= 1 {
		return "/vod/show/" + category + "-----------.html"
	}
	return "/vod/show/" + category + "--------" + strconv.Itoa(page) + "---.html"
}

func dramaqCatalogURL(base, category string, page int) string {
	return base + dramaqCatalogPath(category, page)
}

func parseDramaqCards(body, pageURL string) []Drama {
	seen := map[string]bool{}
	var items []Drama
	for _, match := range reDramaqCard.FindAllStringSubmatch(body, -1) {
		block := match[1]
		id := extractDramaqCardID(block)
		if id == "" || seen[id] {
			continue
		}
		title := ""
		if titleMatch := reDramaqCardTitle.FindStringSubmatch(block); len(titleMatch) > 1 {
			title = cleanText(titleMatch[1])
		}
		if title == "" {
			title = strings.TrimSuffix(cleanText(extractDramaqMeta(block, "name")), " 線上看")
		}
		if title == "" {
			continue
		}
		seen[id] = true
		cover := ""
		for _, img := range reSeriesQImage.FindAllString(block, -1) {
			candidate := firstNonEmpty(extractAttr(img, "data-src"), extractAttr(img, "data-original"), extractAttr(img, "src"))
			if candidate != "" {
				cover = resolveProviderURL(pageURL, candidate)
				break
			}
		}
		if cover == "" {
			if thumb := extractDramaqMeta(block, "thumbnailUrl"); thumb != "" {
				cover = resolveProviderURL(pageURL, thumb)
			}
		}
		region := ""
		if regionMatch := reDramaqCardRegion.FindStringSubmatch(block); len(regionMatch) > 1 {
			region = cleanText(regionMatch[1])
		}
		remark := ""
		if epsMatch := reDramaqCardEps.FindStringSubmatch(block); len(epsMatch) > 1 {
			remark = cleanText(epsMatch[1])
		}
		desc := cleanDramaqDescription(extractDramaqMeta(block, "description"))
		items = append(items, Drama{
			ID:           providerDramaID(sourceDramaq, id),
			Source:       sourceDramaq,
			SourceID:     id,
			Title:        title,
			Name:         title,
			Desc:         desc,
			Intro:        desc,
			Cover:        cover,
			ChannelName:  firstNonEmpty(region, "DramaQ"),
			CategoryName: firstNonEmpty(region, "劇集"),
			Remark:       remark,
		})
	}
	return items
}

func extractDramaqCardID(block string) string {
	for _, link := range reMvffmAnchor.FindAllStringSubmatch(block, -1) {
		href := extractAttr("<a "+link[1]+">", "href")
		if parsed, err := url.Parse(href); err == nil {
			if match := reDramaqDetailPath.FindStringSubmatch(parsed.Path); len(match) > 1 {
				return match[1]
			}
		}
	}
	if contentURL := extractDramaqMeta(block, "contentUrl"); contentURL != "" {
		if parsed, err := url.Parse(contentURL); err == nil {
			if match := reDramaqDetailPath.FindStringSubmatch(parsed.Path); len(match) > 1 {
				return match[1]
			}
		}
	}
	return ""
}

func extractDramaqMeta(block, itemprop string) string {
	for _, tag := range reDramaqMetaTag.FindAllString(block, -1) {
		if strings.EqualFold(strings.TrimSpace(extractAttr(tag, "itemprop")), itemprop) {
			return extractAttr(tag, "content")
		}
	}
	return ""
}

func cleanDramaqDescription(raw string) string {
	text := cleanText(raw)
	if idx := strings.Index(text, "劇情簡介："); idx >= 0 {
		text = strings.TrimSpace(text[idx+len("劇情簡介："):])
	}
	if idx := strings.LastIndex(text, "，線上看"); idx > 0 {
		text = strings.TrimSpace(text[:idx])
	}
	return text
}

func (d *Downloader) dramaqDetail(ctx context.Context, id string) (string, [][]dramaqEpisode, Drama, string, error) {
	if !reDramaqID.MatchString(id) {
		return "", nil, Drama{}, "", errors.New("劇集識別碼無效")
	}
	base := d.providerBaseURL(sourceDramaq)
	address := base + "/vod/detail/" + id + ".html"
	body, err := d.fetchProviderText(ctx, address, base+"/")
	if err != nil {
		return "", nil, Drama{}, address, err
	}
	drama := huangguoDetailMetadata(body, address, sourceDramaq, id)
	if drama.Title == "" {
		if heading := reDramaqHeading.FindStringSubmatch(body); len(heading) > 1 {
			title := cleanText(heading[1])
			drama.Title = title
			drama.Name = title
		}
	}
	if drama.Desc == "" {
		if descMatch := reDramaqDetailDesc.FindStringSubmatch(body); len(descMatch) > 1 {
			desc := cleanText(descMatch[1])
			drama.Desc = desc
			drama.Intro = desc
		}
	}
	if drama.Cover == nil || drama.Cover == "" {
		if cover := directVideoDetailCover(body, address); cover != "" {
			drama.Cover = cover
		}
	}
	if drama.ChannelName == "" {
		drama.ChannelName = "DramaQ"
	}
	if drama.CategoryName == "" {
		drama.CategoryName = "劇集"
	}

	var routes [][]dramaqEpisode
	for _, blockMatch := range reDramaqSourceBlk.FindAllStringSubmatch(body, -1) {
		var route []dramaqEpisode
		seenPath := map[string]bool{}
		for _, link := range reMvffmAnchor.FindAllStringSubmatch(blockMatch[1], -1) {
			href := extractAttr("<a "+link[1]+">", "href")
			parsed, err := url.Parse(href)
			if err != nil {
				continue
			}
			epMatch := reDramaqPlayPath.FindStringSubmatch(parsed.Path)
			if len(epMatch) < 4 || epMatch[1] != id || seenPath[parsed.Path] {
				continue
			}
			seenPath[parsed.Path] = true
			sid, _ := strconv.Atoi(epMatch[2])
			nid, _ := strconv.Atoi(epMatch[3])
			title := cleanText(link[2])
			number := seriesQEpisodeNumber(title, epMatch[3])
			if number < 1 {
				number = nid
			}
			route = append(route, dramaqEpisode{
				path:   parsed.Path,
				title:  title,
				sid:    sid,
				nid:    nid,
				number: number,
			})
		}
		if len(route) > 0 {
			routes = append(routes, route)
		}
	}
	return body, routes, drama, address, nil
}

func dramaqPrimaryRoute(routes [][]dramaqEpisode) []dramaqEpisode {
	if len(routes) == 0 {
		return nil
	}
	best := routes[0]
	for _, route := range routes[1:] {
		if len(route) > len(best) {
			best = route
		}
	}
	ordered := append([]dramaqEpisode{}, best...)
	sort.SliceStable(ordered, func(i, j int) bool {
		if ordered[i].number != ordered[j].number {
			return ordered[i].number < ordered[j].number
		}
		return ordered[i].nid < ordered[j].nid
	})
	return ordered
}

func (d *Downloader) resolveDramaqPlayback(ctx context.Context, task Task) (providerMedia, error) {
	_, id, _ := splitProviderDramaID(task.DramaID)
	if !reDramaqID.MatchString(id) {
		return providerMedia{}, errors.New("劇集識別碼無效")
	}
	base := d.providerBaseURL(sourceDramaq)
	number := chapterEpisodeNumber(task.Chapter, task.Index)
	targetTitle := cleanText(task.Chapter.Title)

	var candidatePaths []string
	seenPath := map[string]bool{}
	if parsed, err := url.Parse(task.Chapter.PageURL); err == nil && reDramaqPlayPath.MatchString(parsed.Path) {
		seenPath[parsed.Path] = true
		candidatePaths = append(candidatePaths, parsed.Path)
	}

	_, routes, _, detailURL, err := d.dramaqDetail(ctx, id)
	if err == nil {
		for _, route := range routes {
			for _, ep := range route {
				if seenPath[ep.path] {
					continue
				}
				if (number > 0 && ep.number == number) || (targetTitle != "" && cleanText(ep.title) == targetTitle) {
					seenPath[ep.path] = true
					candidatePaths = append(candidatePaths, ep.path)
				}
			}
		}
	}
	if len(candidatePaths) == 0 {
		return providerMedia{}, errors.New("DramaQ 找不到對應分集播放頁")
	}

	resolveCtx, cancel := context.WithTimeout(ctx, 18*time.Second)
	defer cancel()
	var lastErr error
	maxAttempts := 6
	for idx, path := range candidatePaths {
		if idx >= maxAttempts || resolveCtx.Err() != nil {
			break
		}
		playURL := base + path
		referer := firstNonEmpty(detailURL, base+"/vod/detail/"+id+".html")
		media, err := d.fetchDramaqPlayMedia(resolveCtx, base, playURL, referer)
		if err != nil {
			lastErr = err
			continue
		}
		resolved, err := d.resolvePlaylistCandidates(resolveCtx, []providerMedia{media})
		if err != nil {
			lastErr = err
			continue
		}
		return resolved, nil
	}
	if lastErr != nil {
		return providerMedia{}, lastErr
	}
	return providerMedia{}, errors.New("DramaQ 暫無可用播放線路")
}

func (d *Downloader) fetchDramaqPlayMedia(ctx context.Context, base, playURL, referer string) (providerMedia, error) {
	body, err := d.fetchProviderText(ctx, playURL, referer)
	if err != nil {
		return providerMedia{}, err
	}
	boxMatch := reDramaqPlayerBox.FindString(body)
	if boxMatch == "" {
		return providerMedia{}, errors.New("DramaQ 播放頁缺少播放器參數")
	}
	form := url.Values{
		"id":    {extractAttr(boxMatch, "data-id")},
		"sid":   {extractAttr(boxMatch, "data-sid")},
		"nid":   {extractAttr(boxMatch, "data-nid")},
		"exp":   {extractAttr(boxMatch, "data-exp")},
		"nonce": {extractAttr(boxMatch, "data-nonce")},
		"sign":  {extractAttr(boxMatch, "data-sign")},
	}
	if form.Get("id") == "" || form.Get("sid") == "" || form.Get("nid") == "" || form.Get("sign") == "" {
		return providerMedia{}, errors.New("DramaQ 播放參數不完整")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, base+"/api.php/play/get", strings.NewReader(form.Encode()))
	if err != nil {
		return providerMedia{}, err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
	req.Header.Set("Accept", "application/json, text/plain, */*")
	req.Header.Set("Origin", base)
	req.Header.Set("Referer", playURL)
	resp, err := d.doCatalogRequestWithTimeout(req, 8*time.Second)
	if err != nil {
		return providerMedia{}, err
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 256*1024))
	if err != nil {
		return providerMedia{}, err
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return providerMedia{}, errors.New("DramaQ 播放介面回傳異常狀態")
	}
	var payload dramaqPlayAPIResponse
	if json.Unmarshal(raw, &payload) != nil {
		return providerMedia{}, errors.New("DramaQ 播放介面回傳格式無效")
	}
	if payload.Code != 1 || !isProviderHTTPMediaURL(payload.URL) {
		return providerMedia{}, errors.New(firstNonEmpty(payload.Msg, "DramaQ 未回傳有效播放地址"))
	}
	if payload.Render != "" && payload.Render != "video" {
		return providerMedia{}, errors.New("DramaQ 此線路僅提供網頁內嵌播放")
	}
	return providerMedia{URL: payload.URL, Referer: base + "/"}, nil
}
