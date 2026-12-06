package core

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"html"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
)

const mvffmBaseURL = "https://www.mvffm.net/movies/"

var (
	reMvffmAnchor    = regexp.MustCompile(`(?is)<a\b([^>]*)>(.*?)</a>`)
	reMvffmQuality   = regexp.MustCompile(`(?is)<span\b[^>]*class=["'][^"']*\bquality\b[^"']*["'][^>]*>(.*?)</span>`)
	reMvffmTitleH3   = regexp.MustCompile(`(?is)<h3[^>]*>(.*?)</h3>`)
	reMvffmWpContent = regexp.MustCompile(`(?is)<div\b[^>]*class=["'][^"']*\bwp-content\b[^"']*["'][^>]*>(.*?)</div>`)
	reMvffmGenres    = regexp.MustCompile(`(?is)<div\b[^>]*class=["'][^"']*\bsgeneros\b[^"']*["'][^>]*>(.*?)</div>`)
	reMvffmVideoURLs = regexp.MustCompile(`(?i)\bvideourls\s*:`)
	reMvffmNonce     = regexp.MustCompile(`(?i)["']nonce["']\s*:\s*["']([a-zA-Z0-9]+)["']`)
	reMvffmSlug      = regexp.MustCompile(`^[a-zA-Z0-9._-]+$`)
)

type mvffmVideoEntry struct {
	Source int    `json:"source"`
	URL    string `json:"url"`
	Type   string `json:"type"`
	Ep     int    `json:"ep"`
	QName  string `json:"qname"`
}

func (d *Downloader) fetchMvffmCategories(ctx context.Context) ([]nativeCategory, error) {
	base := d.providerBaseURL(sourceMvffm)
	body, err := d.fetchProviderText(ctx, base+"/movies/", base+"/")
	if err != nil {
		return nil, err
	}
	categories := parseMvffmCategories(body, base)
	if len(categories) == 0 {
		return nil, errors.New("Movieffm 未返回有效電影分類")
	}
	return categories, nil
}

func parseMvffmCategories(body, base string) []nativeCategory {
	seen := map[string]bool{}
	var out []nativeCategory
	for _, match := range reMvffmAnchor.FindAllStringSubmatch(body, -1) {
		href := extractAttr("<a "+match[1]+">", "href")
		kind, slug, valid := mvffmCategoryFromHref(href, base)
		name := cleanText(match[2])
		if !valid || name == "" || len([]rune(name)) > 24 {
			continue
		}
		id := kind + ":" + slug
		if seen[id] {
			continue
		}
		seen[id] = true
		out = append(out, nativeCategory{ID: id, Name: name})
	}
	return out
}

func (d *Downloader) fetchMvffmCatalogPage(ctx context.Context, page int, category string) ([]Drama, bool, error) {
	if page < 1 {
		page = 1
	}
	if !validMvffmCategory(category) {
		return nil, false, errors.New("站源分類無效")
	}
	base := d.providerBaseURL(sourceMvffm)
	pathPrefix := "/movies/"
	if category != "" {
		parts := strings.SplitN(category, ":", 2)
		pathPrefix = "/" + parts[0] + "/" + parts[1] + "/"
	}
	pageURL := base + pathPrefix
	if page > 1 {
		pageURL = fmt.Sprintf("%s%spage/%d/", base, pathPrefix, page)
	}
	body, err := d.fetchProviderText(ctx, pageURL, base+"/home/")
	if err != nil {
		return nil, false, err
	}
	items := parseMvffmCards(body, pageURL)
	nextToken := fmt.Sprintf("%spage/%d/", pathPrefix, page+1)
	hasMore := strings.Contains(body, nextToken)
	return items, hasMore, nil
}

func parseMvffmCards(rawHTML, pageURL string) []Drama {
	seen := map[string]bool{}
	var out []Drama
	for _, block := range reAnyArticle.FindAllString(rawHTML, -1) {
		if !strings.Contains(block, "/movies/") {
			continue
		}
		slug := mvffmMovieSlug(block, pageURL)
		if slug == "" || seen[slug] {
			continue
		}
		seen[slug] = true
		title := ""
		if h3 := reMvffmTitleH3.FindStringSubmatch(block); len(h3) > 1 {
			title = cleanText(h3[1])
		}
		if title == "" {
			title = cleanText(extractClosestAttr(block, 0, len(block), "alt", "title"))
		}
		if title == "" {
			continue
		}
		cover := resolveProviderURL(pageURL, extractClosestAttr(block, 0, len(block), "data-lazy-src", "data-src", "src"))
		if strings.HasPrefix(cover, "data:") {
			cover = ""
		}
		remark := ""
		if q := reMvffmQuality.FindStringSubmatch(block); len(q) > 1 {
			remark = cleanText(q[1])
		}
		out = append(out, Drama{
			ID:           providerDramaID(sourceMvffm, slug),
			Source:       sourceMvffm,
			SourceID:     slug,
			Title:        title,
			Name:         title,
			Cover:        cover,
			CoverURL:     cover,
			CategoryName: "電影",
			ChannelName:  "Movieffm",
			Remark:       remark,
		})
	}
	return out
}

func (d *Downloader) searchMvffm(ctx context.Context, query string, page int) ([]Drama, bool, error) {
	if page > 1 {
		return nil, false, nil
	}
	query = strings.TrimSpace(query)
	if query == "" {
		return nil, false, nil
	}
	base := d.providerBaseURL(sourceMvffm)
	homeHTML, err := d.fetchProviderText(ctx, base+"/home/", base+"/")
	if err != nil {
		return nil, false, err
	}
	nonces := reMvffmNonce.FindAllStringSubmatch(homeHTML, -1)
	if len(nonces) == 0 {
		return nil, false, errors.New("未取得站源搜尋驗證碼")
	}
	var payload string
	for _, n := range nonces {
		searchURL := fmt.Sprintf("%s/wp-json/dooplay/search/?keyword=%s&nonce=%s", base, url.QueryEscape(query), url.QueryEscape(n[1]))
		body, reqErr := d.fetchProviderText(ctx, searchURL, base+"/home/")
		if reqErr == nil && !strings.Contains(body, `"no_verify_nonce"`) {
			payload = body
			break
		}
	}
	if payload == "" {
		return nil, false, errors.New("站源搜尋驗證失敗")
	}
	if strings.TrimSpace(payload) == "[]" {
		return nil, false, nil
	}
	var rows map[string]struct {
		Title string `json:"title"`
		URL   string `json:"url"`
		Img   string `json:"img"`
	}
	if err := json.Unmarshal([]byte(payload), &rows); err != nil {
		return nil, false, err
	}
	seen := map[string]bool{}
	var out []Drama
	for _, row := range rows {
		slug := mvffmMovieSlug(`<a href="`+html.EscapeString(row.URL)+`">`, base)
		if slug == "" || seen[slug] {
			continue
		}
		seen[slug] = true
		title := strings.TrimSpace(html.UnescapeString(row.Title))
		if title == "" {
			continue
		}
		cover := resolveProviderURL(base+"/", row.Img)
		out = append(out, Drama{
			ID:           providerDramaID(sourceMvffm, slug),
			Source:       sourceMvffm,
			SourceID:     slug,
			Title:        title,
			Name:         title,
			Cover:        cover,
			CoverURL:     cover,
			CategoryName: "電影",
			ChannelName:  "Movieffm",
		})
	}
	return out, false, nil
}

func (d *Downloader) fetchMvffmDetail(ctx context.Context, sourceID string) (Drama, []Chapter, error) {
	slug := cleanID(sourceID)
	if slug == "" || !reMvffmSlug.MatchString(slug) || slug == "." || slug == ".." {
		return Drama{}, nil, errors.New("無效的電影編號")
	}
	base := d.providerBaseURL(sourceMvffm)
	detailURL := fmt.Sprintf("%s/movies/%s/", base, url.PathEscape(slug))
	body, err := d.fetchProviderText(ctx, detailURL, base+"/home/")
	if err != nil {
		return Drama{}, nil, err
	}
	drama := huangguoDetailMetadata(body, detailURL, sourceMvffm, slug)
	drama.ChannelName = "Movieffm"
	if wp := reMvffmWpContent.FindStringSubmatch(body); len(wp) > 1 {
		if desc := cleanText(wp[1]); desc != "" {
			drama.Desc = desc
			drama.Intro = desc
		}
	}
	if gen := reMvffmGenres.FindStringSubmatch(body); len(gen) > 1 {
		var tags []string
		for _, match := range categoryAnchorPattern.FindAllStringSubmatch(gen[1], -1) {
			if name := cleanText(match[2]); name != "" {
				tags = append(tags, name)
			}
		}
		if len(tags) > 0 {
			drama.Tags = tags
			drama.CategoryName = tags[0]
		}
	}
	if drama.CategoryName == "" {
		drama.CategoryName = "電影"
	}

	chapters := parseMvffmVideoChapters(body, slug, detailURL)
	if len(chapters) == 0 {
		return drama, nil, errMovieNoPlaybackRoute
	}
	drama.EpisodeCount = len(chapters)
	return drama, chapters, nil
}

func parseMvffmVideoChapters(body, slug, detailURL string) []Chapter {
	entries := parseMvffmVideoEntries(body)
	if len(entries) == 0 {
		return nil
	}
	var chapters []Chapter
	seen := map[string]bool{}
	for _, entry := range entries {
		streamURL := decodeMvffmURL(entry.URL)
		if !isProviderHTTPMediaURL(streamURL) || !isMvffmMediaType(entry.Type, streamURL) || seen[streamURL] {
			continue
		}
		seen[streamURL] = true
		idx := len(chapters) + 1
		qname := strings.TrimSpace(entry.QName)
		if qname == "" {
			qname = "HD"
		}
		title := fmt.Sprintf("%s 線路 %d", qname, idx)
		chapters = append(chapters, Chapter{
			ID:             providerChapterID(sourceMvffm, slug, strconv.Itoa(idx)),
			Source:         sourceMvffm,
			Title:          title,
			VideoURL:       streamURL,
			PageURL:        detailURL,
			Referer:        detailURL,
			CurrentEpisode: rawEpisode(idx),
		})
	}
	return chapters
}

func parseMvffmVideoEntries(body string) []mvffmVideoEntry {
	for _, match := range reMvffmVideoURLs.FindAllStringIndex(body, -1) {
		relativeStart := strings.IndexByte(body[match[1]:], '[')
		if relativeStart < 0 {
			continue
		}
		start := match[1] + relativeStart
		end, valid := mvffmJSONArrayEnd(body, start)
		if !valid {
			continue
		}
		var entries []mvffmVideoEntry
		if json.Unmarshal([]byte(body[start:end]), &entries) == nil && len(entries) > 0 {
			return entries
		}
	}
	return nil
}

func mvffmJSONArrayEnd(body string, start int) (int, bool) {
	depth := 0
	inString := false
	escaped := false
	for index := start; index < len(body); index++ {
		char := body[index]
		if inString {
			if escaped {
				escaped = false
				continue
			}
			if char == '\\' {
				escaped = true
				continue
			}
			if char == '"' {
				inString = false
			}
			continue
		}
		switch char {
		case '"':
			inString = true
		case '[':
			depth++
		case ']':
			depth--
			if depth == 0 {
				return index + 1, true
			}
		}
	}
	return 0, false
}

func isMvffmMediaType(kind, streamURL string) bool {
	switch strings.ToLower(strings.TrimSpace(kind)) {
	case "hls", "m3u8", "application/x-mpegurl", "application/vnd.apple.mpegurl", "mp4", "video/mp4":
		return true
	case "":
		parsed, err := url.Parse(streamURL)
		if err != nil {
			return false
		}
		extension := strings.ToLower(path.Ext(parsed.Path))
		return extension == ".m3u8" || extension == ".mp4"
	default:
		return false
	}
}

func decodeMvffmURL(encoded string) string {
	value := strings.TrimSpace(encoded)
	if value == "" {
		return ""
	}
	for depth := 0; depth < 3; depth++ {
		if isProviderHTTPMediaURL(value) {
			return value
		}
		var decoded []byte
		for _, encoding := range []*base64.Encoding{
			base64.StdEncoding, base64.RawStdEncoding,
			base64.URLEncoding, base64.RawURLEncoding,
		} {
			if candidate, err := encoding.DecodeString(value); err == nil {
				decoded = candidate
				break
			}
		}
		if len(decoded) > 0 {
			value = strings.TrimSpace(string(decoded))
			continue
		}
		if unescaped, err := url.QueryUnescape(value); err == nil && unescaped != value {
			value = strings.TrimSpace(unescaped)
			continue
		}
		return ""
	}
	if isProviderHTTPMediaURL(value) {
		return value
	}
	return ""
}

func (d *Downloader) resolveMvffmMedia(ctx context.Context, task Task) (providerMedia, error) {
	base := d.providerBaseURL(sourceMvffm)
	_, sourceID, valid := splitProviderDramaID(task.DramaID)
	if !valid {
		return providerMedia{}, errors.New("無效的電影編號")
	}
	_, chapters, err := d.fetchMvffmDetail(ctx, sourceID)
	if err != nil {
		if isProviderHTTPMediaURL(task.Chapter.VideoURL) {
			return providerMedia{
				URL:     task.Chapter.VideoURL,
				Referer: firstNonEmpty(task.Chapter.Referer, base+"/"),
			}, nil
		}
		return providerMedia{}, err
	}
	for _, ch := range chapters {
		if ch.ID == task.Chapter.ID && isProviderHTTPMediaURL(ch.VideoURL) {
			return providerMedia{URL: ch.VideoURL, Referer: firstNonEmpty(ch.Referer, base+"/")}, nil
		}
	}
	for _, ch := range chapters {
		if task.Chapter.VideoURL != "" && ch.VideoURL == task.Chapter.VideoURL && isProviderHTTPMediaURL(ch.VideoURL) {
			return providerMedia{URL: ch.VideoURL, Referer: firstNonEmpty(ch.Referer, base+"/")}, nil
		}
	}
	return providerMedia{}, errors.New("播放線路已更新，請重新開啟電影詳情後再試")
}

func validMvffmCategory(category string) bool {
	if category == "" {
		return true
	}
	parts := strings.SplitN(category, ":", 2)
	if len(parts) != 2 {
		return false
	}
	if parts[0] != "genre" && parts[0] != "cats" {
		return false
	}
	return reMvffmSlug.MatchString(parts[1])
}

func mvffmResolvedURL(raw, base string) (*url.URL, bool) {
	baseURL, err := url.Parse(strings.TrimSpace(base))
	if err != nil || baseURL.Hostname() == "" {
		return nil, false
	}
	address, err := url.Parse(strings.TrimSpace(html.UnescapeString(raw)))
	if err != nil {
		return nil, false
	}
	address = baseURL.ResolveReference(address)
	if (address.Scheme != "http" && address.Scheme != "https") || address.User != nil {
		return nil, false
	}
	baseHost := strings.TrimPrefix(strings.ToLower(baseURL.Hostname()), "www.")
	addressHost := strings.TrimPrefix(strings.ToLower(address.Hostname()), "www.")
	if addressHost == "" || addressHost != baseHost {
		return nil, false
	}
	return address, true
}

func mvffmPathParts(raw, base string) ([]string, bool) {
	address, valid := mvffmResolvedURL(raw, base)
	if !valid {
		return nil, false
	}
	path := strings.Trim(address.Path, "/")
	if path == "" {
		return nil, false
	}
	parts := strings.Split(path, "/")
	for index, part := range parts {
		decoded, err := url.PathUnescape(part)
		if err != nil || decoded == "" || decoded == "." || decoded == ".." {
			return nil, false
		}
		parts[index] = decoded
	}
	return parts, true
}

func mvffmCategoryFromHref(href, base string) (string, string, bool) {
	parts, valid := mvffmPathParts(href, base)
	if !valid || len(parts) != 2 || (parts[0] != "genre" && parts[0] != "cats") || !reMvffmSlug.MatchString(parts[1]) {
		return "", "", false
	}
	return parts[0], parts[1], true
}

func mvffmMovieSlug(rawHTML, base string) string {
	for _, match := range reMvffmAnchor.FindAllStringSubmatch(rawHTML, -1) {
		href := extractAttr("<a "+match[1]+">", "href")
		parts, valid := mvffmPathParts(href, base)
		if valid && len(parts) == 2 && parts[0] == "movies" && reMvffmSlug.MatchString(parts[1]) {
			return parts[1]
		}
	}
	return ""
}
