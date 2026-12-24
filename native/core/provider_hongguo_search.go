package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"golang.org/x/text/unicode/norm"
)

const (
	hongguoSearchTimeout      = 40 * time.Second
	hongguoSearchPageTimeout  = 12 * time.Second
	hongguoSearchPageLimit    = 20
	hongguoSearchPendingLimit = 32
	hongguoSearchNameCount    = 50
)

type hongguoSearchEntry struct {
	Dramas    []Drama
	Total     int
	Limited   bool
	Warning   string
	ExpiresAt time.Time
}

type hongguoSearchCall struct {
	done     chan struct{}
	changed  chan struct{}
	entry    hongguoSearchEntry
	snapshot hongguoSearchEntry
	revision uint64
	err      error
}

type hongguoSearchProgressKey struct{}

func reportHongguoSearchProgress(ctx context.Context, entry hongguoSearchEntry) {
	if progress, ok := ctx.Value(hongguoSearchProgressKey{}).(func(hongguoSearchEntry)); ok && len(entry.Dramas) > 0 {
		entry.Total = max(entry.Total, len(entry.Dramas))
		progress(entry)
	}
}

func hongguoSearchKeyword(keyword string) (string, error) {
	keyword = norm.NFKC.String(strings.TrimSpace(keyword))
	if keyword == "" || !utf8.ValidString(keyword) || utf8.RuneCountInString(keyword) > 80 || strings.IndexFunc(keyword, unicode.IsControl) >= 0 {
		return "", errors.New("请输入 1 至 80 个字符的搜索词")
	}
	return keyword, nil
}

func (downloader *Downloader) searchHongguoDramas(ctx context.Context, keyword string) (hongguoSearchEntry, error) {
	return downloader.searchHongguoDramasProgress(ctx, keyword, nil)
}

func (downloader *Downloader) searchHongguoDramasProgress(ctx context.Context, keyword string, progress func(hongguoSearchEntry)) (hongguoSearchEntry, error) {
	keyword, err := hongguoSearchKeyword(keyword)
	if err != nil {
		return hongguoSearchEntry{}, err
	}
	ctx, cancel := context.WithTimeout(ctx, hongguoSearchTimeout)
	defer cancel()
	client := downloader.hongguoClient()
	for {
		if err := ctx.Err(); err != nil {
			return hongguoSearchEntry{}, err
		}
		client.mu.Lock()
		if cached, found := client.searches[keyword]; found && time.Now().Before(cached.ExpiresAt) {
			client.mu.Unlock()
			return cloneHongguoSearchEntry(cached), nil
		}
		if pending := client.searchPending[keyword]; pending != nil {
			client.mu.Unlock()
			entry, err := downloader.waitHongguoSearch(ctx, pending, progress)
			if (errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded)) && ctx.Err() == nil {
				continue
			}
			return entry, err
		}
		if len(client.searchPending) >= hongguoSearchPendingLimit {
			client.mu.Unlock()
			return hongguoSearchEntry{}, errors.New("红果搜索请求较多，请稍后重试")
		}
		pending := &hongguoSearchCall{done: make(chan struct{}), changed: make(chan struct{})}
		client.searchPending[keyword] = pending
		client.mu.Unlock()
		fetchCtx := context.WithValue(ctx, hongguoSearchProgressKey{}, func(entry hongguoSearchEntry) {
			client.mu.Lock()
			pending.snapshot = cloneHongguoSearchEntry(entry)
			pending.revision++
			close(pending.changed)
			pending.changed = make(chan struct{})
			client.mu.Unlock()
			if progress != nil {
				progress(cloneHongguoSearchEntry(entry))
			}
		})
		entry, err := downloader.fetchHongguoSearch(fetchCtx, keyword)
		client.mu.Lock()

		if err == nil && entry.Warning == "" {
			if len(client.searches) >= 64 {
				client.searches = map[string]hongguoSearchEntry{}
			}
			entry.ExpiresAt = time.Now().Add(5 * time.Minute)
			client.searches[keyword] = entry
		}
		pending.entry, pending.err = entry, err
		delete(client.searchPending, keyword)
		close(pending.done)
		client.mu.Unlock()
		return cloneHongguoSearchEntry(entry), err
	}
}

func (downloader *Downloader) waitHongguoSearch(ctx context.Context, pending *hongguoSearchCall, progress func(hongguoSearchEntry)) (hongguoSearchEntry, error) {
	client := downloader.hongguoClient()
	var revision uint64
	for {
		client.mu.Lock()
		changed := pending.changed
		var update *hongguoSearchEntry
		if progress != nil && pending.revision > revision {
			entry := cloneHongguoSearchEntry(pending.snapshot)
			update = &entry
			revision = pending.revision
		}
		client.mu.Unlock()
		if update != nil {
			progress(*update)
		}
		select {
		case <-ctx.Done():
			return hongguoSearchEntry{}, ctx.Err()
		case <-pending.done:
			return cloneHongguoSearchEntry(pending.entry), pending.err
		case <-changed:
		}
	}
}

func (downloader *Downloader) fetchHongguoSearch(ctx context.Context, keyword string) (hongguoSearchEntry, error) {

	names, namesErr := downloader.fetchHongguoSearchNames(ctx, keyword)
	if err := ctx.Err(); err != nil {
		if errors.Is(err, context.DeadlineExceeded) && len(names) > 0 {
			return hongguoSearchEntry{Dramas: names, Total: len(names), Limited: true, Warning: "搜索已到时限，已保留名称匹配结果，可重试"}, nil
		}
		return hongguoSearchEntry{}, err
	}
	reportHongguoSearchProgress(ctx, hongguoSearchEntry{Dramas: mergeHongguoSearchDramas([]Drama{}, names), Limited: true})
	pageCtx, cancel := context.WithTimeout(ctx, hongguoSearchPageTimeout)
	defer cancel()
	page, pageErr := downloader.fetchHongguoSearchPage(pageCtx, keyword, names)
	if errors.Is(ctx.Err(), context.Canceled) {
		return hongguoSearchEntry{}, ctx.Err()
	}
	if pageErr != nil && namesErr != nil || len(page.Dramas)+len(names) == 0 && (pageErr != nil || namesErr != nil) {
		return hongguoSearchEntry{}, errors.Join(pageErr, namesErr)
	}
	entry := hongguoSearchEntry{Dramas: make([]Drama, 0, len(page.Dramas)+len(names)), Total: page.Total, Limited: page.Limited, Warning: page.Warning}
	for _, batch := range [][]Drama{page.Dramas, names} {
		entry.Dramas = mergeHongguoSearchDramas(entry.Dramas, batch)
	}
	reportHongguoSearchProgress(ctx, entry)
	seasonsLimited := downloader.completeHongguoSearchSeasons(ctx, keyword, &entry)
	if errors.Is(ctx.Err(), context.Canceled) {
		return hongguoSearchEntry{}, ctx.Err()
	}
	seasonsLimited = seasonsLimited || errors.Is(ctx.Err(), context.DeadlineExceeded)
	query := keyword
	sort.SliceStable(entry.Dramas, func(left, right int) bool {
		leftTitle, rightTitle := entry.Dramas[left].DisplayTitle(), entry.Dramas[right].DisplayTitle()
		leftRank, rightRank := hongguoTitleSearchRank(leftTitle, query), hongguoTitleSearchRank(rightTitle, query)
		if leftRank != rightRank {
			return leftRank < rightRank
		}
		leftBase, leftSeason, leftUnit, _ := hongguoSearchSeason(leftTitle)
		rightBase, rightSeason, rightUnit, _ := hongguoSearchSeason(rightTitle)
		if leftSeason > 0 && rightSeason > 0 && leftUnit == rightUnit && hongguoSearchText(leftBase) == hongguoSearchText(rightBase) {
			return leftSeason < rightSeason
		}
		return false
	})
	if pageErr != nil {
		entry.Warning = appendHongguoSearchWarning(entry.Warning, hongguoSearchPageWarning(pageErr))
	} else if namesErr != nil {
		entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果名称检索暂不可用，结果可能缺少部分剧集，可重试")
	}
	if seasonsLimited {
		if entry.Warning != "" {
			entry.Warning += "；"
		}
		entry.Warning += "部分季数暂未补齐，已保留当前结果，可重试"
	}
	entry.Limited = entry.Limited || pageErr != nil || namesErr != nil || seasonsLimited
	if entry.Total < len(entry.Dramas) {
		entry.Total = len(entry.Dramas)
	}
	return entry, nil
}

func hongguoSearchPageWarning(err error) string {
	if err == nil {
		return ""
	}
	if strings.Contains(err.Error(), "HTTP 444") {
		return "红果综合搜索接口被风控 HTTP 444，已保留名称匹配结果，可重试"
	}
	return "红果综合搜索暂不可用，已保留名称匹配结果，可重试"
}

func hongguoSearchCatalogMatches(catalog []Drama, keyword string) []Drama {
	matched := make([]Drama, 0, len(catalog))
	for _, drama := range catalog {
		title := drama.DisplayTitle()
		if title == "" || hongguoTitleSearchRank(title, keyword) > 3 {
			continue
		}
		matched = append(matched, drama)
	}
	sort.SliceStable(matched, func(left, right int) bool {
		return hongguoTitleSearchRank(matched[left].DisplayTitle(), keyword) < hongguoTitleSearchRank(matched[right].DisplayTitle(), keyword)
	})
	return matched
}

func nativeDramaToSearchDrama(item nativeDrama) Drama {
	episodes := ""
	if item.Episodes > 0 {
		episodes = strconv.Itoa(item.Episodes)
	}
	return Drama{
		ID: item.ID, Source: item.Source, SourceID: item.SourceID,
		Title: item.Title, Name: item.Title,
		Desc: item.Description, Intro: item.Description,
		Cover: item.Cover, CoverURL: item.Cover,
		TotalEpisode: episodes, EpisodeCount: episodes,
		CategoryName: item.Category, ChannelName: "红果",
	}
}

func (engine *nativeEngine) hongguoCatalogSearchMatches(keyword string) []Drama {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	keys := make([]string, 0, len(engine.catalogs))
	for key := range engine.catalogs {
		if base, _, categorized := strings.Cut(key, "|"); categorized && base == sourceHongguo || key == sourceHongguo {
			keys = append(keys, key)
		}
	}
	sort.Strings(keys)
	merged := make([]Drama, 0)
	for _, key := range keys {
		for _, item := range engine.catalogs[key] {
			merged = append(merged, nativeDramaToSearchDrama(item))
		}
	}
	return hongguoSearchCatalogMatches(merged, keyword)
}

func appendHongguoSearchWarning(current, next string) string {
	if current == "" {
		return next
	}
	if next == "" || strings.Contains(current, next) {
		return current
	}
	return current + "；" + next
}

func mergeHongguoSearchDramas(dramas, batch []Drama) []Drama {
	positions := make(map[string]int, len(dramas)+len(batch))
	for index, drama := range dramas {
		positions[drama.ID] = index
	}
	for _, drama := range batch {
		if drama.ID == "" {
			continue
		}
		if index, found := positions[drama.ID]; found {
			dramas[index] = mergeDramaMetadata(dramas[index], drama)
		} else {
			positions[drama.ID] = len(dramas)
			dramas = append(dramas, drama)
		}
	}
	return dramas
}

func (downloader *Downloader) fetchHongguoSearchNames(ctx context.Context, keyword string) ([]Drama, error) {
	records, err := downloader.fetchHongguoSuggestionRecords(ctx, keyword, hongguoSearchNameCount)
	if err != nil {
		return nil, err
	}
	dramas := make([]Drama, 0, len(records))
	for _, record := range records {

		if record.WordType != "short_play_name" || !hongguoNumericID.MatchString(mapString(record.VideoData, "series_id_str", "series_id")) {
			continue
		}
		drama := hongguoDramaFromAny(map[string]any{"video_data": record.VideoData, "name": record.Name, "keyword": record.Keyword}, "短剧")
		if drama.ID != "" && drama.DisplayTitle() != drama.SourceID {
			dramas = append(dramas, drama)
		}
	}
	return dramas, nil
}

func cloneHongguoSearchEntry(entry hongguoSearchEntry) hongguoSearchEntry {
	entry.Dramas = append([]Drama{}, entry.Dramas...)
	for index := range entry.Dramas {
		entry.Dramas[index].Tags = append([]string(nil), entry.Dramas[index].Tags...)
	}
	return entry
}

func hongguoSearchText(text string) string {
	normalized := strings.Map(func(r rune) rune {
		if unicode.IsSpace(r) || unicode.IsPunct(r) {
			return -1
		}
		return unicode.ToLower(r)
	}, norm.NFKC.String(text))
	if normalized == "" {
		return strings.ToLower(strings.TrimSpace(text))
	}
	return normalized
}

func hongguoTitleSearchRank(title, query string) int {
	words := strings.FieldsFunc(norm.NFKC.String(query), func(r rune) bool { return unicode.IsSpace(r) || unicode.IsPunct(r) })
	query = hongguoSearchText(query)
	title = hongguoSearchText(title)
	switch {
	case title == query:
		return 0
	case strings.HasPrefix(title, query):
		return 1
	case strings.Contains(title, query):
		return 2
	default:
		matches := 0
		for _, word := range words {
			if strings.Contains(title, hongguoSearchText(word)) {
				matches++
			}
		}
		if len(words) > 0 && matches == len(words) {
			return 3
		}
		return 4
	}
}

func (downloader *Downloader) fetchHongguoSearchPage(ctx context.Context, keyword string, names []Drama) (hongguoSearchEntry, error) {
	entry := hongguoSearchEntry{Dramas: make([]Drama, 0)}
	seen := make(map[string]bool)
	var pageSize, received int
	var totalPages int
	if appDramas, appErr := downloader.fetchHongguoSearchAppPage(ctx, keyword); appErr == nil && len(appDramas) > 0 {
		entry.Dramas = appDramas
		entry.Limited = true
		entry.Warning = appendHongguoSearchWarning(entry.Warning, "紅果網頁搜索接口常態被風控，已改用紅果 App 搜索接口（含游標分頁）")
		if entry.Total < len(entry.Dramas) {
			entry.Total = len(entry.Dramas)
		}
		return entry, nil
	}
	for pageNumber := 1; pageNumber <= hongguoSearchPageLimit; pageNumber++ {
		pageCtx, cancel := context.WithTimeout(ctx, hongguoSearchPageTimeout)
		page, rows, err := downloader.fetchHongguoSearchAPIPage(pageCtx, keyword, pageNumber)
		cancel()
		if err != nil {
			if pageNumber == 1 {
				if appDramas, appErr := downloader.fetchHongguoSearchAppPage(pageCtx, keyword); appErr == nil && len(appDramas) > 0 {
					entry.Dramas = appDramas
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "紅果網頁搜索接口被風控，已改用紅果 App 搜索接口取得結果")
					if entry.Total < len(entry.Dramas) {
						entry.Total = len(entry.Dramas)
					}
					return entry, nil
				}
				if suggestDramas, suggestErr := downloader.fetchHongguoSearchSuggestPage(pageCtx, keyword); suggestErr == nil && len(suggestDramas) > 0 {
					entry.Dramas = suggestDramas
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "紅果網頁搜索接口被風控，已改用紅果 App 聯想搜索接口取得結果")
					if entry.Total < len(entry.Dramas) {
						entry.Total = len(entry.Dramas)
					}
					return entry, nil
				}
				if len(names) > 0 {
					entry.Dramas = names
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "紅果網頁搜索接口被風控，已改用紅果聯想搜索接口取得結果")
					if entry.Total < len(entry.Dramas) {
						entry.Total = len(entry.Dramas)
					}
					return entry, nil
				}
				return hongguoSearchEntry{}, err
			}
			entry.Limited = true
			entry.Warning = "红果搜索后续页面暂不可用，已保留已取得结果，可重试"
			break
		}
		if pageNumber == 1 {
			pageSize = len(rows)
		}
		if total := atoiDefault(mapString(page, "totalCount", "total_count", "total"), 0); total > entry.Total {
			entry.Total = total
		}
		if pages := atoiDefault(firstNonEmpty(mapString(page, "totalPages", "total_pages", "totalPage", "total_page", "pageCount")), 0); pages > totalPages {
			totalPages = pages
		}
		for _, row := range rows {
			drama := hongguoDramaFromAny(row, "短剧")
			if drama.ID != "" && !seen[drama.ID] {
				seen[drama.ID] = true
				entry.Dramas = append(entry.Dramas, drama)
			}
		}
		received += len(rows)
		if pageNumber == 1 && len(rows) > 0 && len(entry.Dramas) == 0 {
			return hongguoSearchEntry{}, errors.New("红果搜索结果中没有可识别的剧集")
		}
		if len(rows) == 0 || pageSize == 0 || len(rows) < pageSize ||
			entry.Total > 0 && received >= entry.Total || totalPages > 0 && pageNumber >= totalPages {
			break
		}
		if pageNumber == hongguoSearchPageLimit {
			entry.Limited = true
		}
	}
	if entry.Total < len(entry.Dramas) {
		entry.Total = len(entry.Dramas)
	}
	entry.Limited = entry.Limited || entry.Total > received
	return entry, nil
}

func hongguoSearchTabCursor(payload map[string]any) string {
	for _, tabRaw := range anyList(payload["search_tabs"]) {
		tab, ok := tabRaw.(map[string]any)
		if !ok {
			continue
		}
		if atoiDefault(mapString(tab, "tab_type"), -1) != 11 {
			continue
		}
		if next := firstNonEmpty(mapString(tab, "next_offset"), mapString(tab, "offset")); next != "" {
			return next
		}
	}
	return ""
}

func (downloader *Downloader) fetchHongguoSearchPlainFallback(ctx context.Context, pageURL string) (string, error) {
	plainURL := pageURL
	if strings.HasPrefix(plainURL, "https://") {
		plainURL = "http://" + strings.TrimPrefix(plainURL, "https://")
	}
	plainCtx, cancel := context.WithTimeout(ctx, hongguoSearchPageTimeout)
	defer cancel()
	return downloader.fetchPlainBrowserText(plainCtx, plainURL, hongguoBaseURL+"/", hongguoWebPlainUA, hongguoSearchPageTimeout)
}

func (downloader *Downloader) fetchHongguoSearchAPIPage(ctx context.Context, keyword string, pageNumber int) (map[string]any, []any, error) {
	params := url.Values{"query": {keyword}, "page": {strconv.Itoa(pageNumber)}}
	pageURL := hongguoBaseURL + "/api/search/result/?" + params.Encode()
	body, err := downloader.fetchProviderText(ctx, pageURL, hongguoBaseURL+"/")
	if err != nil {
		if fallbackBody, fallbackErr := downloader.fetchHongguoSearchPlainFallback(ctx, pageURL); fallbackErr == nil && strings.TrimSpace(fallbackBody) != "" {
			body = fallbackBody
		}
	}
	if err != nil && strings.TrimSpace(body) == "" {
		return nil, nil, err
	}
	var response map[string]any
	decoder := json.NewDecoder(strings.NewReader(body))
	decoder.UseNumber()
	if err := decoder.Decode(&response); err != nil {
		return nil, nil, errors.New("红果搜索接口回传格式无效")
	}
	page := response
	if data := nestedMap(response, "data"); len(data) > 0 {
		page = data
	}
	for _, key := range []string{"totalPages", "total_pages", "totalPage", "total_page", "pageCount"} {
		if _, exists := page[key]; !exists {
			if value, found := response[key]; found {
				page[key] = value
			}
		}
	}
	if code := mapString(response, "code"); code != "" && code != "0" && !strings.EqualFold(code, "success") {
		return nil, nil, errors.New("红果搜索接口暂不可用：" + firstNonEmpty(mapString(response, "message", "msg"), "请求失败"))
	}
	rows, valid := page["searchList"].([]any)
	if !valid {
		return nil, nil, errors.New("红果搜索接口未回传结果清单")
	}
	return page, rows, nil
}

func (downloader *Downloader) fetchHongguoSearchAppPage(ctx context.Context, keyword string) ([]Drama, error) {
	pagePayload, pageErr := downloader.hongguoAppRequest(ctx, http.MethodGet, "/reading/bookapi/search/page/v", url.Values{
		"query":         {keyword},
		"page":          {"0"},
		"count":         {"10"},
		"tab_name":      {"feed"},
		"search_source": {"1"},
	}, nil)
	dramas := make([]Drama, 0, 20)
	seen := make(map[string]bool)
	if pageErr == nil {
		for _, drama := range hongguoDramasFromSearchRows(pagePayload["data"]) {
			if drama.ID == "" || seen[drama.ID] {
				continue
			}
			seen[drama.ID] = true
			dramas = append(dramas, drama)
		}
		if nextOffset := hongguoSearchTabCursor(pagePayload); nextOffset != "" {
			for pageNo := 1; pageNo <= 5; pageNo++ {
				nextCtx, nextCancel := context.WithTimeout(ctx, hongguoSearchPageTimeout)
				nextPayload, nextErr := downloader.hongguoAppRequest(nextCtx, http.MethodGet, "/reading/bookapi/search/page/v", url.Values{
					"query":         {keyword},
					"page":          {strconv.Itoa(pageNo)},
					"offset":        {nextOffset},
					"count":         {"10"},
					"tab_name":      {"feed"},
					"search_source": {"1"},
				}, nil)
				nextCancel()
				if nextErr != nil {
					break
				}
				for _, drama := range hongguoDramasFromSearchRows(nextPayload["data"]) {
					if drama.ID == "" || seen[drama.ID] {
						continue
					}
					seen[drama.ID] = true
					dramas = append(dramas, drama)
				}
				nextOffset = hongguoSearchTabCursor(nextPayload)
				if nextOffset == "" {
					break
				}
			}
		}
		if len(dramas) > 0 {
			return dramas, nil
		}
	}
	extra := url.Values{
		"query":         {keyword},
		"tab_name":      {"feed"},
		"search_source": {"1"},
		"offset":        {"0"},
		"count":         {"10"},
		"use_correct":   {"true"},
	}
	payload, err := downloader.hongguoAppRequest(ctx, http.MethodGet, "/reading/bookapi/search/tab/v", extra, nil)
	if err != nil {
		return nil, err
	}
	tabs := anyList(payload["search_tabs"])
	for _, tabRaw := range tabs {
		tab, ok := tabRaw.(map[string]any)
		if !ok {
			continue
		}
		for _, rowRaw := range anyList(tab["data"]) {
			row, ok := rowRaw.(map[string]any)
			if !ok {
				continue
			}
			cell := hongguoSearchCellToMap(row)
			if cell == nil {
				continue
			}
			drama := hongguoDramaFromAny(cell, "紅果搜索")
			if drama.ID == "" || seen[drama.ID] {
				continue
			}
			seen[drama.ID] = true
			dramas = append(dramas, drama)
		}
	}
	return dramas, nil
}

func hongguoDramasFromSearchRows(rows any) []Drama {
	dramas := make([]Drama, 0, 10)
	seen := make(map[string]bool)
	for _, rowRaw := range anyList(rows) {
		row, ok := rowRaw.(map[string]any)
		if !ok {
			continue
		}
		cell := hongguoSearchCellToMap(row)
		if cell == nil {
			if lynxText, ok := row["lynx_data"].(string); ok && strings.TrimSpace(lynxText) != "" {
				var lynx map[string]any
				if json.Unmarshal([]byte(lynxText), &lynx) == nil {
					for _, cellRaw := range anyList(lynx["cell_data"]) {
						cellMap, ok := cellRaw.(map[string]any)
						if !ok {
							continue
						}
						if c := hongguoSearchCellToMap(cellMap); c != nil {
							drama := hongguoDramaFromAny(c, "紅果搜索")
							if drama.ID == "" || seen[drama.ID] {
								continue
							}
							seen[drama.ID] = true
							dramas = append(dramas, drama)
						}
					}
				}
			}
			continue
		}
		drama := hongguoDramaFromAny(cell, "紅果搜索")
		if drama.ID == "" || seen[drama.ID] {
			continue
		}
		seen[drama.ID] = true
		dramas = append(dramas, drama)
	}
	return dramas
}

func (downloader *Downloader) fetchHongguoSearchSuggestPage(ctx context.Context, keyword string) ([]Drama, error) {
	payload, appErr := downloader.hongguoAppRequest(ctx, http.MethodGet, "/reading/bookapi/search/suggest/v", url.Values{"query": {keyword}}, nil)
	if appErr == nil {
		rows := anyList(nestedMap(payload, "data")["query_result_v2"])
		dramas := make([]Drama, 0, len(rows))
		seen := make(map[string]bool)
		for _, rowRaw := range rows {
			row, ok := rowRaw.(map[string]any)
			if !ok {
				continue
			}
			drama := hongguoDramaFromAny(row, "紅果聯想搜索")
			if drama.ID == "" || seen[drama.ID] {
				continue
			}
			seen[drama.ID] = true
			dramas = append(dramas, drama)
		}
		if len(dramas) > 0 {
			return dramas, nil
		}
	}
	return downloader.fetchHongguoSearchNames(ctx, keyword)
}

func hongguoSearchCellToMap(row map[string]any) map[string]any {
	seriesID := firstNonEmpty(mapString(row, "book_id", "search_result_id"))
	if seriesID == "" {
		if inner := nestedMap(row, "video_data"); len(inner) > 0 {
			seriesID = firstNonEmpty(mapString(inner, "series_id_str", "series_id"))
		}
	}
	if seriesID == "" || !hongguoNumericID.MatchString(seriesID) {
		return nil
	}
	videoData := row["video_data"]
	if list := anyList(videoData); len(list) > 0 {
		if first, ok := list[0].(map[string]any); ok {
			videoData = first
		}
	}
	vd, _ := videoData.(map[string]any)
	detail := nestedMap(row, "video_detail")
	inner := nestedMap(vd, "video_detail")
	album := nestedMap(vd, "album_info")
	title := ""
	if highlight := nestedMap(row, "search_high_light"); highlight != nil {
		title = mapString(nestedMap(highlight, "title"), "text")
	}
	if title == "" {
		title = firstNonEmpty(mapString(detail, "series_title"), mapString(vd, "series_title", "title"), mapString(inner, "series_title"), mapString(album, "title"))
	}
	title = strings.TrimSpace(strings.NewReplacer("<", "", ">", "").Replace(title))
	if title == "" {
		return nil
	}
	out := map[string]any{
		"series_id_str": seriesID,
		"series_title":  title,
	}
	count := firstNonEmpty(mapString(detail, "episode_cnt"), mapString(vd, "episode_cnt"), mapString(inner, "episode_cnt"), mapString(album, "episode_cnt"))
	if count != "" {
		out["episode_cnt"] = count
	}
	cover := firstNonEmpty(mapString(inner, "series_cover"), mapString(vd, "series_cover", "cover"), mapString(row, "series_cover", "cover"))
	if cover != "" {
		out["series_cover"] = cover
	}
	score := firstNonEmpty(mapString(vd, "score"), mapString(inner, "score"), mapString(album, "score"))
	if score != "" {
		out["score"] = score
	}
	return out
}

