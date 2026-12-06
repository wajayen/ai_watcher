package core

import (
	"context"
	"errors"
	"fmt"
	"html"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

const missavBaseURL = "https://missav.ws"

const (
	missavResolveTimeout = 25 * time.Second
	missavProbeTimeout   = 5 * time.Second
	missavProbeLimit     = 10
)

var (
	reMissavAnchor       = regexp.MustCompile(`(?is)<a\b([^>]*)>(.*?)</a>`)
	reMissavSlug         = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,119}$`)
	reMissavUUID         = regexp.MustCompile(`(?i)[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}`)
	reMissavSurritUUID   = regexp.MustCompile(`(?i)surrit\.com[\\/]+([a-f0-9-]{36})[\\/]+`)
	reMissavDuration     = regexp.MustCompile(`^\d{1,3}:\d{2}(?::\d{2})?$`)
	reMissavDurationLead = regexp.MustCompile(`^\d{1,3}:\d{2}(?::\d{2})?\s+`)
	reMissavQuality      = regexp.MustCompile(`(?i)/(?:([0-9]{3,4})p|[0-9]{3,4}x([0-9]{3,4}))/`)
	reMissavPlaylistURL  = regexp.MustCompile(`(?i)(?:https?:)?//[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`)
)

func newMissavProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchMissavCategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			return engine.downloader.fetchMissavCatalogPage(ctx, page, category)
		},
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			items, more, err := engine.downloader.searchMissav(ctx, query, page)
			return nativeProviderSearchPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchMissavDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return downloader.resolveMissavMedia(ctx, task)
		},
	}
}

func (d *Downloader) fetchMissavCategories(ctx context.Context) ([]nativeCategory, error) {
	base := d.providerBaseURL(sourceMissav)
	categories := []nativeCategory{
		{ID: "release", Name: "最新上架"},
		{ID: "new", Name: "最近更新"},
		{ID: "uncensored-leak", Name: "無碼"},
	}
	body, err := d.fetchProviderText(ctx, base+"/en/genres", base+"/")
	if err != nil {
		return categories, nil
	}
	seen := map[string]bool{}
	for _, category := range categories {
		seen[category.ID] = true
	}
	for _, match := range reMissavAnchor.FindAllStringSubmatch(body, -1) {
		href := extractAttr("<a "+match[1]+">", "href")
		slug, valid := missavGenreSlug(href, base)
		name := cleanText(match[2])
		id := "genre:" + slug
		if !valid || name == "" || seen[id] {
			continue
		}
		seen[id] = true
		categories = append(categories, nativeCategory{ID: id, Name: name})
	}
	return categories, nil
}

func (d *Downloader) fetchMissavCatalogPage(ctx context.Context, page int, category string) (nativeProviderCatalogPage, error) {
	if page < 1 {
		page = 1
	}
	if category == "" {
		category = "release"
	}
	if !validNativeCategory(sourceMissav, category) {
		return nativeProviderCatalogPage{}, errors.New("站源分類無效")
	}
	base := d.providerBaseURL(sourceMissav)
	pageURL := base + "/en/" + category
	if strings.HasPrefix(category, "genre:") {
		pageURL = base + "/en/genres/" + url.PathEscape(strings.TrimPrefix(category, "genre:"))
	}
	if page > 1 {
		pageURL += fmt.Sprintf("?page=%d", page)
	}
	body, err := d.fetchProviderText(ctx, pageURL, d.providerBaseURL(sourceMissav)+"/")
	if err != nil {
		return nativeProviderCatalogPage{}, missavRequestError("目錄", err)
	}
	items := parseMissavCards(body, pageURL)
	return nativeProviderCatalogPage{Items: items, HasMore: missavPageHasMore(body, page+1)}, nil
}

func (d *Downloader) searchMissav(ctx context.Context, query string, page int) ([]Drama, bool, error) {
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, false, nil
	}
	if page < 1 {
		page = 1
	}
	base := d.providerBaseURL(sourceMissav)
	pageURL := base + "/cn/search/" + url.PathEscape(query)
	if page > 1 {
		pageURL += fmt.Sprintf("?page=%d", page)
	}
	body, err := d.fetchProviderText(ctx, pageURL, base+"/")
	if err != nil {
		return nil, false, missavRequestError("搜尋", err)
	}
	return parseMissavCards(body, pageURL), missavPageHasMore(body, page+1), nil
}

func parseMissavCards(rawHTML, pageURL string) []Drama {
	seen := map[string]bool{}
	var out []Drama
	for _, match := range reMissavAnchor.FindAllStringSubmatch(rawHTML, -1) {
		href := extractAttr("<a "+match[1]+">", "href")
		slug, valid := missavVideoSlug(href, pageURL)
		if !valid || seen[slug] {
			continue
		}
		block := match[1] + ">" + match[2]
		title := missavCardTitle(match[2])
		if title == "" {
			title = missavCardTitle(extractAttr(block, "title", "aria-label", "alt"))
		}
		if title == "" {
			continue
		}
		seen[slug] = true
		cover := resolveProviderURL(pageURL, extractClosestAttr(block, 0, len(block), "data-src", "data-original", "src"))
		if strings.HasPrefix(cover, "data:") {
			cover = ""
		}
		out = append(out, Drama{
			ID:           providerDramaID(sourceMissav, slug),
			Source:       sourceMissav,
			SourceID:     slug,
			Title:        title,
			Name:         title,
			Cover:        cover,
			CoverURL:     cover,
			CategoryName: "成人",
			ChannelName:  "MissAV",
		})
	}
	return out
}

func missavCardTitle(raw string) string {
	title := strings.TrimSpace(reMissavDurationLead.ReplaceAllString(cleanText(raw), ""))
	if reMissavDuration.MatchString(title) {
		return ""
	}
	return title
}

func missavPageHasMore(rawHTML string, nextPage int) bool {
	for _, match := range reMissavAnchor.FindAllStringSubmatch(rawHTML, -1) {
		href := extractAttr("<a "+match[1]+">", "href")
		text := strings.ToLower(cleanText(match[2]))
		if strings.Contains(strings.ToLower(href), fmt.Sprintf("page=%d", nextPage)) || text == "next" || text == "下一頁" {
			return true
		}
	}
	return false
}

func (d *Downloader) fetchMissavDetail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	slug := strings.ToLower(cleanID(sourceID))
	if !reMissavSlug.MatchString(slug) {
		return Drama{}, nil, errors.New("無效的影片編號")
	}
	base := d.providerBaseURL(sourceMissav)
	detailURL := base + "/en/" + url.PathEscape(slug)
	body, err := d.fetchProviderText(ctx, detailURL, base+"/")
	if err != nil {
		return Drama{}, nil, missavRequestError("影片詳情", err)
	}
	drama := huangguoDetailMetadata(body, detailURL, sourceMissav, slug)
	drama.ChannelName = "MissAV"
	drama.CategoryName = "成人"
	if title := extractPageTitle(body); title != "" {
		drama.Title, drama.Name = title, title
	}
	chapters := []Chapter{{
		ID:             providerChapterID(sourceMissav, slug, "video"),
		Source:         sourceMissav,
		Title:          "正片",
		VideoURL:       "missav-play://" + slug,
		PageURL:        detailURL,
		Referer:        detailURL,
		CurrentEpisode: rawEpisode(1),
	}}
	drama.EpisodeCount = 1
	return drama, chapters, nil
}

func missavVideoSlug(raw, base string) (string, bool) {
	address, err := url.Parse(strings.TrimSpace(html.UnescapeString(raw)))
	if err != nil {
		return "", false
	}
	baseURL, err := url.Parse(base)
	if err != nil || baseURL.Hostname() == "" {
		return "", false
	}
	address = baseURL.ResolveReference(address)
	if !strings.EqualFold(address.Hostname(), baseURL.Hostname()) || address.Scheme != "https" && address.Scheme != "http" {
		return "", false
	}
	parts := strings.Split(strings.Trim(address.Path, "/"), "/")
	languageIndex := -1
	for index, part := range parts {
		if part == "en" || part == "cn" || part == "zh" || part == "ja" || part == "zh-TW" || part == "zh-CN" {
			languageIndex = index
			break
		}
	}
	if languageIndex < 0 || languageIndex != len(parts)-2 {
		return "", false
	}
	slug := strings.ToLower(parts[languageIndex+1])
	if !reMissavSlug.MatchString(slug) || slug == "release" || slug == "new" || slug == "uncensored-leak" || slug == "genres" || slug == "makers" || slug == "actresses" || slug == "search" {
		return "", false
	}
	return slug, true
}

func missavGenreSlug(raw, base string) (string, bool) {
	address, err := url.Parse(strings.TrimSpace(html.UnescapeString(raw)))
	if err != nil {
		return "", false
	}
	baseURL, err := url.Parse(base)
	if err != nil || baseURL.Hostname() == "" {
		return "", false
	}
	address = baseURL.ResolveReference(address)
	if !strings.EqualFold(address.Hostname(), baseURL.Hostname()) {
		return "", false
	}
	parts := strings.Split(strings.Trim(address.Path, "/"), "/")
	languageIndex := -1
	for index, part := range parts {
		if part == "en" || part == "cn" || part == "zh" || part == "ja" || part == "zh-TW" || part == "zh-CN" {
			languageIndex = index
			break
		}
	}
	if languageIndex < 0 || languageIndex != len(parts)-3 || parts[languageIndex+1] != "genres" {
		return "", false
	}
	slug := parts[languageIndex+2]
	if !reMissavSlug.MatchString(strings.ToLower(slug)) {
		return "", false
	}
	return slug, true
}

func parseMissavPlayerUUIDs(rawHTML string) []string {
	seen := map[string]bool{}
	var out []string
	add := func(value string) {
		value = strings.ToLower(value)
		if !reMissavUUID.MatchString(value) || seen[value] {
			return
		}
		seen[value] = true
		out = append(out, value)
	}
	for _, match := range reMissavSurritUUID.FindAllStringSubmatch(rawHTML, -1) {
		if len(match) > 1 {
			add(match[1])
		}
	}
	for _, match := range reMissavUUID.FindAllString(rawHTML, -1) {
		add(match)
	}
	return out
}

func (d *Downloader) resolveMissavMedia(ctx context.Context, task Task) (providerMedia, error) {
	ctx, cancel := context.WithTimeout(ctx, missavResolveTimeout)
	defer cancel()
	base := d.providerBaseURL(sourceMissav)
	pageURL := strings.TrimSpace(task.Chapter.PageURL)
	if pageURL == "" {
		_, slug, valid := splitProviderDramaID(task.DramaID)
		if !valid {
			slug = strings.TrimPrefix(task.Chapter.VideoURL, "missav-play://")
		}
		if !reMissavSlug.MatchString(strings.ToLower(slug)) {
			return providerMedia{}, errors.New("缺少影片頁面連結")
		}
		pageURL = base + "/en/" + strings.ToLower(slug)
	}
	body, err := d.fetchProviderText(ctx, pageURL, pageURL)
	if err != nil {
		return providerMedia{}, missavRequestError("影片頁", err)
	}
	uuids := parseMissavPlayerUUIDs(body)
	if len(uuids) > 2 {
		uuids = uuids[:2]
	}
	candidates := missavPlaylistCandidates(body, pageURL, uuids)
	if len(candidates) == 0 {
		return providerMedia{}, errors.New("MissAV 頁面未提供可辨識的播放清單或播放識別碼")
	}
	var rejected error
	for _, candidate := range candidates {
		if err := ctx.Err(); err != nil {
			return providerMedia{}, err
		}
		probeCtx, probeCancel := context.WithTimeout(ctx, missavProbeTimeout)
		playlist, finalURL, requestErr := d.fetchMediaPlaylist(probeCtx, candidate, pageURL)
		probeCancel()
		if requestErr != nil {
			if rejected == nil && missavAccessRejected(requestErr) {
				rejected = requestErr
			}
			continue
		}
		header, _, _ := strings.Cut(strings.TrimSpace(playlist), "\n")
		if strings.TrimSpace(header) != "#EXTM3U" {
			continue
		}
		media := providerMedia{URL: finalURL, Referer: pageURL, Playlist: playlist}
		media.Variants = parseMissavPlaylistVariants(playlist, finalURL, pageURL)
		if len(media.Variants) == 0 {
			if !strings.Contains(playlist, "\n#EXTINF:") {
				continue
			}
			media.Quality = missavQualityFromURL(candidate)
		}
		return media, nil
	}
	if err := ctx.Err(); err != nil {
		return providerMedia{}, err
	}
	if rejected != nil {
		return providerMedia{}, missavRequestError("播放清單", rejected)
	}
	return providerMedia{}, errors.New("MissAV 播放頁未找到有效的 HLS 播放清單")
}

func missavAccessRejected(err error) bool {
	var backoff *requestBackoff
	if errors.As(err, &backoff) {
		return backoff.status == http.StatusForbidden || backoff.reason != ""
	}
	var failure *catalogHTTPError
	return errors.As(err, &failure) && (failure.status == http.StatusForbidden || failure.reason != "")
}

func missavRequestError(stage string, err error) error {
	if !missavAccessRejected(err) {
		return err
	}
	return fmt.Errorf("MissAV %s存取受限：%w。您可在瀏覽器開啟站源並依網站提示操作", stage, err)
}

func missavPlaylistCandidates(page, pageURL string, ids []string) []string {
	hosts := []string{"surrit.com", "c.surrit.com"}
	paths := []string{
		"playlist.m3u8", "720p/video.m3u8", "1280x720/video.m3u8",
		"480p/video.m3u8", "854x480/video.m3u8", "1080p/video.m3u8",
		"1920x1080/video.m3u8", "360p/video.m3u8",
	}
	candidates := make([]string, 0, missavProbeLimit)
	seen := make(map[string]bool)
	add := func(address string) {
		if len(candidates) < missavProbeLimit && !seen[address] {
			candidates = append(candidates, address)
			seen[address] = true
		}
	}
	page = html.UnescapeString(strings.ReplaceAll(page, `\/`, "/"))
	for _, match := range reMissavPlaylistURL.FindAllString(page, -1) {
		address := resolveProviderURL(pageURL, match)
		parsed, err := url.Parse(address)
		if err == nil && parsed.Scheme == "https" && parsed.User == nil &&
			(strings.EqualFold(parsed.Host, "surrit.com") || strings.EqualFold(parsed.Host, "c.surrit.com")) {
			add(address)
		}
	}
	for _, path := range paths {
		for _, host := range hosts {
			for _, id := range ids {
				if len(candidates) == missavProbeLimit {
					return candidates
				}
				add(fmt.Sprintf("https://%s/%s/%s", host, id, path))
			}
		}
	}
	return candidates
}

func parseMissavPlaylistVariants(playlist, playlistURL, referer string) []providerMedia {
	lines := strings.Split(strings.ReplaceAll(playlist, "\r\n", "\n"), "\n")
	seen := map[string]bool{}
	var variants []providerMedia
	for index, line := range lines {
		line = strings.TrimSpace(line)
		if !strings.HasPrefix(line, "#EXT-X-STREAM-INF:") {
			continue
		}
		attributes := nativeHLSAttributes(line)
		resolution := strings.Split(attributes["RESOLUTION"], "x")
		quality := 0
		if len(resolution) == 2 {
			quality, _ = strconv.Atoi(resolution[1])
		}
		if quality <= 0 {
			quality = missavQualityFromName(attributes["NAME"])
		}
		for next := index + 1; next < len(lines); next++ {
			uri := strings.TrimSpace(lines[next])
			if uri == "" || strings.HasPrefix(uri, "#") {
				continue
			}
			address := resolveProviderURL(playlistURL, uri)
			if !isProviderHTTPMediaURL(address) || seen[address] {
				break
			}
			seen[address] = true
			if quality <= 0 {
				quality = missavQualityFromURL(address)
			}
			variants = append(variants, providerMedia{URL: address, Referer: referer, Quality: quality})
			break
		}
	}
	return variants
}

func missavQualityFromURL(raw string) int {
	parsed, err := url.Parse(raw)
	if err != nil {
		return 0
	}
	match := reMissavQuality.FindStringSubmatch(parsed.Path)
	if len(match) < 3 {
		return 0
	}
	value := match[1]
	if value == "" {
		value = match[2]
	}
	quality, _ := strconv.Atoi(value)
	return quality
}

func missavQualityFromName(name string) int {
	value := strings.TrimSuffix(strings.ToLower(strings.TrimSpace(name)), "p")
	quality, _ := strconv.Atoi(value)
	return quality
}
