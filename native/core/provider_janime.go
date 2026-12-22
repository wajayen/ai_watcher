package core

import (
	"context"
	"encoding/json"
	"errors"
	"html"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode"
)

const (
	sourceJanime       = "janime"
	janimeBaseURL      = "https://janime.cc"
	janimeCoverBaseURL = "https://covers.janime.cc"
	janimePageSize     = 24
	janimeIndexTTL     = 10 * time.Minute
)

var (
	reJanimeID         = regexp.MustCompile(`^\d{1,12}$`)
	reJanimeIsland     = regexp.MustCompile(`(?is)<astro-island\b[^>]*component-url=["'][^"']*EpisodePlayer[^"']*["'][^>]*>`)
	reJanimeOGDesc     = regexp.MustCompile(`(?is)<meta\b[^>]*property=["']og:description["'][^>]*content=["']([^"']*)["']`)
	reJanimeOGDescAlt  = regexp.MustCompile(`(?is)<meta\b[^>]*content=["']([^"']*)["'][^>]*property=["']og:description["']`)
	janimeIndexMu      sync.Mutex
	janimeIndexCached  []janimeIndexEntry
	janimeIndexFetched time.Time
)

var janimeCategories = []nativeCategory{
	{ID: "tv", Name: "TV 動畫"},
	{ID: "movie", Name: "劇場版"},
	{ID: "ova", Name: "OVA / 特別篇"},
	{ID: "web", Name: "網路動畫"},
	{ID: "top", Name: "高分排行"},
}

type janimeIndexEntry struct {
	ID       int
	Title    string
	AltTitle string
	Year     int
	Date     string
	Platform string
	Season   string
	Genres   []string
	Score    float64
	Norm     string
	AltNorm  string
}

type janimePlayerProps struct {
	Episodes   []janimeEpisode `json:"episodes"`
	AnimeTitle string          `json:"animeTitle"`
	AnimeCover string          `json:"animeCover"`
	Platform   string          `json:"platform"`
}

type janimeEpisode struct {
	Slug        string              `json:"slug"`
	Title       string              `json:"title"`
	DisplayName string              `json:"displayName"`
	URL         string              `json:"url"`
	Sort        float64             `json:"sort"`
	Type        string              `json:"type"`
	Airdate     string              `json:"airdate"`
	Sources     janimeSourceBuckets `json:"sources"`
}

type janimeSourceBuckets struct {
	Standard []janimeStreamSource `json:"standard"`
	Overseas []janimeStreamSource `json:"overseas"`
}

type janimeStreamSource struct {
	URL      string             `json:"url"`
	Type     string             `json:"type"`
	Lang     string             `json:"lang"`
	Quality  string             `json:"quality"`
	SubGroup string             `json:"sub_group"`
	Parts    []janimeSourcePart `json:"parts"`
}

type janimeSourcePart struct {
	Part  int    `json:"part"`
	Title string `json:"title"`
	URL   string `json:"url"`
}

func validJanimeCategory(category string) bool {
	for _, item := range janimeCategories {
		if item.ID == category {
			return true
		}
	}
	return false
}

func newJanimeAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		pagedSearch: true,
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return append([]nativeCategory{}, janimeCategories...), nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if category != "" && !validJanimeCategory(category) {
				return nativeProviderCatalogPage{}, errors.New("動漫分類無效")
			}
			if page < 1 || page > 10000 {
				return nativeProviderCatalogPage{}, errors.New("頁碼無效")
			}
			entries, err := engine.downloader.janimeIndex(ctx)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			filtered := filterJanimeCatalog(entries, category)
			if len(filtered) == 0 {
				return nativeProviderCatalogPage{}, errors.New("簡愛動漫目錄暫無資料")
			}
			paged, hasMore := paginateJanimeEntries(filtered, page, janimePageSize)
			items := make([]Drama, 0, len(paged))
			for _, entry := range paged {
				items = append(items, entry.toDrama())
			}
			return nativeProviderCatalogPage{Items: items, HasMore: hasMore}, nil
		},
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			query = strings.TrimSpace(query)
			if query == "" || len([]rune(query)) > 128 || page < 1 || page > 10000 {
				return nativeProviderSearchPage{}, errors.New("動漫搜尋關鍵字或頁碼無效")
			}
			entries, err := engine.downloader.janimeIndex(ctx)
			if err != nil {
				return nativeProviderSearchPage{}, err
			}
			matched := searchJanimeEntries(entries, query)
			paged, hasMore := paginateJanimeEntries(matched, page, janimePageSize)
			items := make([]Drama, 0, len(paged))
			for _, entry := range paged {
				items = append(items, entry.toDrama())
			}
			return nativeProviderSearchPage{Page: page, Items: items, HasMore: hasMore}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			return d.janimeDetail(ctx, id)
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			return d.resolveJanimePlayback(ctx, task)
		},
	}
}

func (d *Downloader) janimeIndex(ctx context.Context) ([]janimeIndexEntry, error) {
	janimeIndexMu.Lock()
	if len(janimeIndexCached) > 0 && time.Since(janimeIndexFetched) < janimeIndexTTL {
		cached := append([]janimeIndexEntry(nil), janimeIndexCached...)
		janimeIndexMu.Unlock()
		return cached, nil
	}
	janimeIndexMu.Unlock()

	base := d.providerBaseURL(sourceJanime)
	var body string
	var err error
	for _, index := range []string{"/search-index.zh-tw.min.json", "/search-index.min.json"} {
		body, err = d.fetchProviderText(ctx, base+index, base+"/zh-tw/")
		if err == nil {
			break
		}
	}
	if err != nil {
		return nil, err
	}
	var raw [][]json.RawMessage
	if err := json.Unmarshal([]byte(body), &raw); err != nil {
		return nil, errors.New("簡愛動漫目錄格式無效")
	}
	entries := make([]janimeIndexEntry, 0, len(raw))
	for _, row := range raw {
		if len(row) < 9 {
			continue
		}
		var entry janimeIndexEntry
		if json.Unmarshal(row[0], &entry.ID) != nil || entry.ID <= 0 {
			continue
		}
		_ = json.Unmarshal(row[1], &entry.Title)
		_ = json.Unmarshal(row[2], &entry.AltTitle)
		_ = json.Unmarshal(row[3], &entry.Year)
		_ = json.Unmarshal(row[4], &entry.Date)
		_ = json.Unmarshal(row[5], &entry.Platform)
		_ = json.Unmarshal(row[6], &entry.Season)
		_ = json.Unmarshal(row[7], &entry.Genres)
		_ = json.Unmarshal(row[8], &entry.Score)
		entry.Title = cleanText(entry.Title)
		entry.AltTitle = cleanText(entry.AltTitle)
		if entry.Title == "" {
			continue
		}
		entry.Norm = normalizeJanimeSearchText(entry.Title)
		entry.AltNorm = normalizeJanimeSearchText(entry.AltTitle)
		entries = append(entries, entry)
	}
	if len(entries) == 0 {
		return nil, errors.New("簡愛動漫未提供可辨識的目錄")
	}

	janimeIndexMu.Lock()
	janimeIndexCached = append([]janimeIndexEntry(nil), entries...)
	janimeIndexFetched = time.Now()
	janimeIndexMu.Unlock()
	return entries, nil
}

func (e janimeIndexEntry) toDrama() Drama {
	idStr := strconv.Itoa(e.ID)
	scoreStr := ""
	if e.Score > 0 {
		scoreStr = strconv.FormatFloat(e.Score, 'f', 1, 64)
	}
	categoryLabel := janimePlatformName(e.Platform)
	if categoryLabel == "" {
		categoryLabel = "動漫"
	}
	drama := Drama{
		ID:           providerDramaID(sourceJanime, idStr),
		Source:       sourceJanime,
		SourceID:     idStr,
		Title:        e.Title,
		Name:         e.Title,
		ChannelName:  "簡愛動漫",
		CategoryName: categoryLabel,
		Cover:        janimeCoverBaseURL + "/" + idStr + ".webp",
		Score:        scoreStr,
		OnlineDate:   providerReleaseDate(e.Date),
		Tags:         append([]string(nil), e.Genres...),
	}
	return drama
}

func janimePlatformName(platform string) string {
	switch strings.ToLower(strings.TrimSpace(platform)) {
	case "tv":
		return "TV 動畫"
	case "movie":
		return "劇場版"
	case "ova":
		return "OVA / 特別篇"
	case "web":
		return "網路動畫"
	default:
		return "動漫"
	}
}

func filterJanimeCatalog(entries []janimeIndexEntry, category string) []janimeIndexEntry {
	out := make([]janimeIndexEntry, 0, len(entries))
	for _, entry := range entries {
		if category == "" || category == "top" || strings.EqualFold(entry.Platform, category) {
			out = append(out, entry)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if category == "top" && out[i].Score != out[j].Score {
			return out[i].Score > out[j].Score
		}
		if out[i].Date != out[j].Date {
			return out[i].Date > out[j].Date
		}
		if out[i].Year != out[j].Year {
			return out[i].Year > out[j].Year
		}
		return out[i].ID > out[j].ID
	})
	return out
}

func searchJanimeEntries(entries []janimeIndexEntry, query string) []janimeIndexEntry {
	normQuery := normalizeJanimeSearchText(query)
	fields := strings.Fields(strings.ToLower(query))
	tokens := make([]string, 0, len(fields))
	for _, f := range fields {
		if norm := normalizeJanimeSearchText(f); norm != "" {
			tokens = append(tokens, norm)
		}
	}
	if normQuery == "" && len(tokens) == 0 {
		return nil
	}
	type scoredEntry struct {
		entry janimeIndexEntry
		rank  int
	}
	var hits []scoredEntry
	for _, entry := range entries {
		rank := scoreJanimeMatch(entry, normQuery, tokens)
		if rank > 0 {
			hits = append(hits, scoredEntry{entry: entry, rank: rank})
		}
	}
	sort.SliceStable(hits, func(i, j int) bool {
		if hits[i].rank != hits[j].rank {
			return hits[i].rank > hits[j].rank
		}
		if hits[i].entry.Date != hits[j].entry.Date {
			return hits[i].entry.Date > hits[j].entry.Date
		}
		return hits[i].entry.ID > hits[j].entry.ID
	})
	out := make([]janimeIndexEntry, len(hits))
	for i, hit := range hits {
		out[i] = hit.entry
	}
	return out
}

func scoreJanimeMatch(entry janimeIndexEntry, normQuery string, tokens []string) int {
	if normQuery != "" {
		if entry.Norm == normQuery || entry.AltNorm == normQuery {
			return 1000
		}
		if strings.Contains(entry.Norm, normQuery) {
			return 600
		}
		if entry.AltNorm != "" && strings.Contains(entry.AltNorm, normQuery) {
			return 400
		}
	}
	if len(tokens) > 1 {
		allMatch := true
		for _, tok := range tokens {
			if !strings.Contains(entry.Norm, tok) && !strings.Contains(entry.AltNorm, tok) {
				allMatch = false
				break
			}
		}
		if allMatch {
			return 250
		}
	}
	for _, g := range entry.Genres {
		if normQuery != "" && strings.Contains(normalizeJanimeSearchText(g), normQuery) {
			return 150
		}
	}
	return 0
}

func normalizeJanimeSearchText(value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(strings.TrimSpace(value)) {
		if unicode.IsLetter(r) || unicode.IsNumber(r) {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func paginateJanimeEntries(entries []janimeIndexEntry, page, size int) ([]janimeIndexEntry, bool) {
	if page < 1 || size < 1 {
		return nil, false
	}
	start := (page - 1) * size
	if start >= len(entries) {
		return nil, false
	}
	end := start + size
	hasMore := end < len(entries)
	if end > len(entries) {
		end = len(entries)
	}
	return entries[start:end], hasMore
}

func (d *Downloader) janimePlayerData(ctx context.Context, id string) (janimePlayerProps, string, string, error) {
	if !reJanimeID.MatchString(id) {
		return janimePlayerProps{}, "", "", errors.New("動漫識別碼無效")
	}
	base := d.providerBaseURL(sourceJanime)
	detailURL := base + "/zh-tw/watch/" + id
	body, err := d.fetchProviderText(ctx, detailURL, base+"/zh-tw/")
	if err != nil {
		return janimePlayerProps{}, "", detailURL, err
	}
	tag := reJanimeIsland.FindString(body)
	if tag == "" {
		return janimePlayerProps{}, "", detailURL, errors.New("簡愛動漫頁面缺少播放資料")
	}
	rawProps := html.UnescapeString(extractAttr(tag, "props"))
	if rawProps == "" {
		return janimePlayerProps{}, "", detailURL, errors.New("簡愛動漫播放資料為空")
	}
	var encoded map[string]any
	if err := json.Unmarshal([]byte(rawProps), &encoded); err != nil {
		return janimePlayerProps{}, "", detailURL, errors.New("簡愛動漫播放資料格式無效")
	}
	decoded := make(map[string]any, len(encoded))
	for k, v := range encoded {
		decoded[k] = decodeAstroProp(v)
	}
	normalizedBytes, err := json.Marshal(decoded)
	if err != nil {
		return janimePlayerProps{}, "", detailURL, err
	}
	var props janimePlayerProps
	if err := json.Unmarshal(normalizedBytes, &props); err != nil {
		return janimePlayerProps{}, "", detailURL, errors.New("簡愛動漫分集資料解析失敗")
	}
	sort.SliceStable(props.Episodes, func(i, j int) bool {
		if props.Episodes[i].Sort != props.Episodes[j].Sort {
			return props.Episodes[i].Sort < props.Episodes[j].Sort
		}
		return props.Episodes[i].Slug < props.Episodes[j].Slug
	})
	return props, body, detailURL, nil
}

func decodeAstroProp(val any) any {
	pair, ok := val.([]any)
	if !ok || len(pair) != 2 {
		return val
	}
	kind, ok := pair[0].(float64)
	if !ok {
		return val
	}
	switch int(kind) {
	case 0:
		if obj, ok := pair[1].(map[string]any); ok {
			out := make(map[string]any, len(obj))
			for k, v := range obj {
				out[k] = decodeAstroProp(v)
			}
			return out
		}
		return pair[1]
	case 1:
		if arr, ok := pair[1].([]any); ok {
			out := make([]any, len(arr))
			for i, item := range arr {
				out[i] = decodeAstroProp(item)
			}
			return out
		}
		return pair[1]
	default:
		return pair[1]
	}
}

func (d *Downloader) janimeDetail(ctx context.Context, id string) (string, Drama, []Chapter, error) {
	props, body, detailURL, err := d.janimePlayerData(ctx, id)
	if err != nil {
		return "", Drama{}, nil, err
	}
	if len(props.Episodes) == 0 {
		return "", Drama{}, nil, errors.New("簡愛動漫暫無可播放分集")
	}
	title := cleanText(props.AnimeTitle)
	if title == "" {
		title = extractPageTitle(body)
	}
	cover := strings.TrimSpace(props.AnimeCover)
	if cover == "" {
		cover = janimeCoverBaseURL + "/" + id + ".webp"
	}
	desc := extractJanimeOGDesc(body)
	drama := Drama{
		ID:           providerDramaID(sourceJanime, id),
		Source:       sourceJanime,
		SourceID:     id,
		Title:        title,
		Name:         title,
		Desc:         desc,
		Intro:        desc,
		ChannelName:  "簡愛動漫",
		CategoryName: janimePlatformName(props.Platform),
		Cover:        cover,
		EpisodeCount: len(props.Episodes),
		TotalEpisode: len(props.Episodes),
	}
	if entries, idxErr := d.janimeIndex(ctx); idxErr == nil {
		if idInt, convErr := strconv.Atoi(id); convErr == nil {
			for _, entry := range entries {
				if entry.ID == idInt {
					if entry.Score > 0 {
						drama.Score = strconv.FormatFloat(entry.Score, 'f', 1, 64)
					}
					drama.OnlineDate = providerReleaseDate(entry.Date)
					drama.Tags = append([]string(nil), entry.Genres...)
					break
				}
			}
		}
	}
	chapters := make([]Chapter, 0, len(props.Episodes))
	for i, ep := range props.Episodes {
		epNum := i + 1
		epTitle := firstNonEmpty(cleanText(ep.DisplayName), cleanText(ep.Title), "第"+strconv.Itoa(epNum)+"話")
		pageURL := detailURL
		if slug := strings.TrimSpace(ep.Slug); slug != "" {
			pageURL = detailURL + "?ep=" + url.QueryEscape(slug)
		}
		chapters = append(chapters, Chapter{
			ID:             providerChapterID(sourceJanime, id, strconv.Itoa(epNum)),
			Source:         sourceJanime,
			Title:          epTitle,
			PageURL:        pageURL,
			Referer:        detailURL,
			CurrentEpisode: json.RawMessage(strconv.Itoa(epNum)),
		})
	}
	return title, drama, chapters, nil
}

func extractJanimeOGDesc(body string) string {
	for _, re := range []*regexp.Regexp{reJanimeOGDesc, reJanimeOGDescAlt} {
		if m := re.FindStringSubmatch(body); len(m) > 1 {
			desc := cleanText(html.UnescapeString(m[1]))
			if idx := strings.Index(desc, "劇情簡介："); idx >= 0 {
				desc = strings.TrimSpace(desc[idx+len("劇情簡介："):])
			}
			return desc
		}
	}
	return ""
}

func (d *Downloader) resolveJanimePlayback(ctx context.Context, task Task) (providerMedia, error) {
	_, id, _ := splitProviderDramaID(task.DramaID)
	props, _, detailURL, err := d.janimePlayerData(ctx, id)
	if err != nil {
		return providerMedia{}, err
	}
	if len(props.Episodes) == 0 {
		return providerMedia{}, errors.New("簡愛動漫暫無可播放分集")
	}
	selected := selectJanimeEpisode(props.Episodes, task)
	if selected == nil {
		return providerMedia{}, errors.New("簡愛動漫找不到對應分集")
	}
	base := d.providerBaseURL(sourceJanime)
	referer := firstNonEmpty(detailURL, base+"/")
	candidates := janimeStreamCandidates(*selected, base, referer)
	if len(candidates) == 0 {
		return providerMedia{}, errors.New("簡愛動漫此分集暫無可用播放地址")
	}
	resolveMedia, resolveErr := d.resolvePlaylistCandidates(ctx, candidates)
	if resolveErr == nil {
		return resolveMedia, nil
	}
	var block *requestBackoff
	if errors.As(resolveErr, &block) && block.status == 403 {
		delay := time.Until(block.until)
		if delay < 60*time.Second {
			delay = 60 * time.Second
		}
		if delay > 75*time.Second {
			delay = 75 * time.Second
		}
		select {
		case <-ctx.Done():
			return providerMedia{}, ctx.Err()
		case <-time.After(delay):
		}
		if retryMedia, retryErr := d.resolvePlaylistCandidates(ctx, candidates); retryErr == nil {
			return retryMedia, nil
		}
	}
	return providerMedia{}, resolveErr
}

func selectJanimeEpisode(episodes []janimeEpisode, task Task) *janimeEpisode {
	number := chapterEpisodeNumber(task.Chapter, task.Index)
	if number >= 1 && number <= len(episodes) && task.Chapter.ID == providerChapterID(sourceJanime, splitJanimeSourceID(task.DramaID), strconv.Itoa(number)) {
		return &episodes[number-1]
	}
	if parsed, err := url.Parse(task.Chapter.PageURL); err == nil {
		if slug := strings.TrimSpace(parsed.Query().Get("ep")); slug != "" {
			for i := range episodes {
				if strings.TrimSpace(episodes[i].Slug) == slug {
					return &episodes[i]
				}
			}
		}
	}
	targetTitle := cleanText(task.Chapter.Title)
	if targetTitle != "" {
		for i := range episodes {
			if cleanText(episodes[i].DisplayName) == targetTitle || cleanText(episodes[i].Title) == targetTitle {
				return &episodes[i]
			}
		}
	}
	if number >= 1 && number <= len(episodes) {
		return &episodes[number-1]
	}
	return nil
}

func splitJanimeSourceID(dramaID string) string {
	_, id, _ := splitProviderDramaID(dramaID)
	return id
}

func janimeStreamCandidates(ep janimeEpisode, base, referer string) []providerMedia {
	var candidates []providerMedia
	seen := map[string]bool{}
	add := func(rawURL string) {
		rawURL = strings.TrimSpace(rawURL)
		if !isProviderHTTPMediaURL(rawURL) || seen[rawURL] {
			return
		}
		seen[rawURL] = true
		candidates = append(candidates, providerMedia{URL: rawURL, Referer: referer, credentials: &providerMediaCredentials{
			origin:    base,
			referer:   referer,
			userAgent: janimeBrowserUA,
		}})
		if mirrorURL := mirrorJanimeStreamHost(rawURL); mirrorURL != "" && !seen[mirrorURL] {
			seen[mirrorURL] = true
			candidates = append(candidates, providerMedia{URL: mirrorURL, Referer: referer, credentials: &providerMediaCredentials{
				origin:    base,
				referer:   referer,
				userAgent: janimeBrowserUA,
			}})
		}
	}
	for _, s := range ep.Sources.Overseas {
		if len(s.Parts) <= 1 && strings.EqualFold(strings.TrimSpace(s.Lang), "cht") {
			add(s.URL)
		}
	}
	for _, s := range ep.Sources.Standard {
		add(s.URL)
	}
	for _, s := range ep.Sources.Overseas {
		if len(s.Parts) <= 1 {
			add(s.URL)
		}
	}
	add(ep.URL)
	for _, s := range ep.Sources.Overseas {
		add(s.URL)
	}
	return candidates
}

func mirrorJanimeStreamHost(rawURL string) string {
	parsed, err := url.Parse(rawURL)
	if err != nil || !strings.EqualFold(parsed.Hostname(), "stream.janime.cc") {
		return ""
	}
	parsed.Host = "janime.cc"
	return parsed.String()
}

const janimeBrowserUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Safari/537.36"
