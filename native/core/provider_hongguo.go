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
	"slices"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/beilunyang/openhongguo/sdk"
)

const hongguoBaseURL = "https://hongguoduanju.com"

func (d *Downloader) fetchHongguoDramas(ctx context.Context) ([]Drama, error) {
	initialized := hongguoCatalogInitialized(d.hongguoCatalogSnapshot())
	dramas, appErr := d.fetchHongguoAppCatalog(ctx)
	if len(dramas) > 0 || appErr == nil && initialized {
		return dramas, appErr
	}
	if ctx.Err() != nil {
		return dramas, ctx.Err()
	}
	webDramas, webErr := d.fetchHongguoWebDramas(ctx)
	if len(webDramas) > 0 && webErr == nil {
		return webDramas, nil
	}
	return webDramas, errors.Join(appErr, webErr)
}

func (d *Downloader) fetchHongguoWebDramas(ctx context.Context) ([]Drama, error) {
	routes := []struct {
		path string
		name string
	}{
		{path: "real-drama", name: "真人剧"},
		{path: "comic-drama", name: "漫剧"},
		{path: "ai-drama", name: "AI剧"},
		{path: "comic", name: "动漫"},
	}
	type routeResult struct {
		dramas []Drama
		err    error
	}
	results := make(chan routeResult, len(routes))
	for _, route := range routes {
		route := route
		go func() {
			dramas, err := d.fetchHongguoRoute(ctx, route.path, route.name)
			results <- routeResult{dramas: dramas, err: err}
		}()
	}
	seen := map[string]bool{}
	var out []Drama
	var failures []error
	for range routes {
		result := <-results
		if result.err != nil {
			failures = append(failures, result.err)
		}
		for _, drama := range result.dramas {
			if drama.ID != "" && !seen[drama.ID] {
				seen[drama.ID] = true
				out = append(out, drama)
			}
		}
	}
	sort.SliceStable(out, func(i, j int) bool { return out[i].DisplayTitle() < out[j].DisplayTitle() })
	return out, errors.Join(failures...)
}

func (d *Downloader) fetchHongguoRoute(ctx context.Context, route, category string) ([]Drama, error) {
	pages := d.cfg.MaxPagesPerSort
	if pages < 1 {
		pages = 1
	}
	var dramas []Drama
	seen := map[string]bool{}
	for page := 1; page <= pages; page++ {
		items, totalPages, err := d.fetchHongguoCategoryPage(ctx, route+"?page="+strconv.Itoa(page), category)
		if err != nil {
			return dramas, fmt.Errorf("%s: %w", category, err)
		}
		if totalPages > pages {
			pages = totalPages
			if pages > 500 {
				pages = 500
			}
		}
		reportLibraryProgress(ctx, sourceHongguo, items, nil, false)
		added := 0
		for _, drama := range items {
			if !seen[drama.ID] {
				seen[drama.ID] = true
				dramas = append(dramas, drama)
				added++
			}
		}
		if added == 0 || len(items) < 24 {
			break
		}
	}
	return dramas, nil
}

func (d *Downloader) fetchHongguoCategoryPage(ctx context.Context, route, category string) ([]Drama, int, error) {
	body, err := d.fetchProviderText(ctx, hongguoBaseURL+"/category/"+route, hongguoBaseURL+"/")
	if err != nil {
		return nil, 0, err
	}
	data := parseRouterData(body)
	page := routerLoaderMap(data, "category_page", "category_$")
	if len(page) == 0 || page["isSuccess"] == false {
		return nil, 0, errors.New("红果分类数据不可用，可能是页面结构或访问权限变化")
	}
	items := anyList(page["recommendList"])
	out := make([]Drama, 0, len(items))
	for _, item := range items {
		if dr := hongguoDramaFromAny(item, category); dr.ID != "" {
			out = append(out, dr)
		}
	}
	pages, _ := strconv.Atoi(mapString(nestedMap(page, "pagination"), "totalPages"))
	return out, pages, nil
}

func (d *Downloader) fetchHongguoChapters(ctx context.Context, sourceID string) (string, []Chapter, error) {
	sourceID = strings.TrimPrefix(strings.TrimSpace(sourceID), "hg-series-v1:")
	if sourceID == "" {
		return "", nil, fmt.Errorf("empty hongguo sourceID")
	}
	entry, appErr := d.hongguoAppDetail(ctx, sourceID)
	if appErr == nil {
		return entry.Drama.DisplayTitle(), append([]Chapter(nil), entry.Chapters...), nil
	}
	if ctx.Err() != nil {
		return "", nil, ctx.Err()
	}
	title, chapters, webErr := d.fetchHongguoWebChapters(ctx, sourceID)
	if webErr == nil {
		return title, chapters, nil
	}
	return "", nil, fmt.Errorf("App 详情失败: %v；网页详情失败: %w", publicError(appErr), webErr)
}

func (d *Downloader) fetchHongguoWebChapters(ctx context.Context, sourceID string) (string, []Chapter, error) {
	body, err := d.fetchHongguoWebPage(ctx, hongguoBaseURL+"/detail?series_id="+url.QueryEscape(sourceID), hongguoBaseURL+"/")
	if err != nil {
		return "", nil, err
	}
	return parseHongguoWebChapters(body, sourceID)
}

func parseHongguoWebChapters(body, sourceID string) (string, []Chapter, error) {
	data := parseRouterData(body)
	page := routerLoaderMap(data, "detail_page", "detail_")
	detail, _ := page["seriesDetail"].(map[string]any)
	if len(detail) == 0 {
		return "", nil, fmt.Errorf("hongguo detail is empty")
	}
	title := firstNonEmpty(mapString(detail, "series_name", "series_title", "name"), sourceID)
	vids := anyList(detail["vid_list"])
	chapters := make([]Chapter, 0, len(vids))
	seen := map[string]bool{}
	for i, v := range vids {
		vid := strings.TrimSpace(fmt.Sprint(v))
		if !hongguoNumericID.MatchString(vid) || seen[vid] {
			return title, nil, errors.New("红果网页分集 ID 无效或重复")
		}
		seen[vid] = true
		idx := i + 1
		chapters = append(chapters, Chapter{ID: providerChapterID(sourceHongguo, sourceID, vid), Source: sourceHongguo, Title: fmt.Sprintf("第%d集", idx), VideoURL: "hongguo-cenc://" + vid, CurrentEpisode: rawEpisode(idx)})
	}
	total, _ := strconv.Atoi(mapString(detail, "episode_cnt", "total_episode", "episode_count"))
	if total <= 0 {
		return title, nil, errors.New("红果网页未提供可核对的总集数")
	}
	if err := validateHongguoEpisodeList(chapters, total); err != nil {
		return title, nil, err
	}
	return title, chapters, nil
}

func parseRouterData(raw string) map[string]any {
	idx := regexp.MustCompile(`(?s)(?:window\.)?_ROUTER_DATA\s*=\s*`).FindStringIndex(raw)
	if idx == nil {
		return nil
	}
	var data map[string]any
	dec := json.NewDecoder(strings.NewReader(raw[idx[1]:]))
	dec.UseNumber()
	if err := dec.Decode(&data); err != nil {
		return nil
	}
	return data
}

func (d *Downloader) resolveHongguoMedia(ctx context.Context, task Task) (providerMedia, error) {
	source, seriesID, ok := splitProviderDramaID(task.DramaID)
	if !ok || source != sourceHongguo {
		return providerMedia{}, fmt.Errorf("红果章节缺少剧 ID，请刷新剧库后重新加入队列")
	}
	videoID := strings.TrimPrefix(task.Chapter.VideoURL, "hongguo-cenc://")
	if !hongguoNumericID.MatchString(videoID) || !hongguoNumericID.MatchString(seriesID) {
		return providerMedia{}, fmt.Errorf("红果章节 ID 无效，请重新获取章节")
	}
	raceCtx, cancel := context.WithCancel(ctx)
	defer cancel()
	routes := []struct {
		name string
		run  func(context.Context) (providerMedia, error)
	}{
		{"OpenHG", func(c context.Context) (providerMedia, error) { return d.resolveHongguoOpenHGMedia(c, videoID) }},
		{"V5", func(c context.Context) (providerMedia, error) {
			return d.resolveHongguoV5Playback(c, seriesID, videoID)
		}},
		{"App", func(c context.Context) (providerMedia, error) { return d.resolveHongguoAppMedia(c, videoID) }},
	}
	type raceResult struct {
		name  string
		media providerMedia
		err   error
	}
	results := make(chan raceResult, len(routes))
	for _, route := range routes {
		route := route
		go func() {
			media, err := route.run(raceCtx)
			results <- raceResult{name: route.name, media: media, err: err}
		}()
	}
	var openHGErr, v5Err, nativeErr error
	var raced providerMedia
	var racedOK bool
	for range routes {
		result := <-results
		switch result.name {
		case "OpenHG":
			openHGErr = result.err
		case "V5":
			v5Err = result.err
		case "App":
			nativeErr = result.err
		}
		if result.err == nil && !racedOK {
			racedOK, raced = true, result.media
			cancel()
		}
	}
	if racedOK {
		return d.pickHongguoFastMedia(ctx, raced), nil
	}
	if err := ctx.Err(); err != nil {
		return providerMedia{}, err
	}
	media, pageErr := d.resolveHongguoWebMedia(ctx, seriesID, videoID)
	if pageErr == nil {
		return d.pickHongguoFastMedia(ctx, media), nil
	}
	if err := ctx.Err(); err != nil {
		return providerMedia{}, err
	}
	if errors.Is(openHGErr, sdk.ErrAnonymousLimited) {
		openHGErr = fmt.Errorf("%w (anonymous device may be rate-limited)", openHGErr)
	}
	if d.allowHongguoFallback != nil && !d.allowHongguoFallback.Load() {
		return providerMedia{}, fmt.Errorf(
			"紅果第三方備援取流已停用；V5：%v；OpenHG：%v；App：%v；網頁：%w",
			publicError(v5Err), publicError(openHGErr), publicError(nativeErr), pageErr,
		)
	}
	media, apiErr := d.resolveHongguoPlaybackAPI(ctx, seriesID, videoID)
	if apiErr == nil {
		return d.pickHongguoFastMedia(ctx, media), nil
	}
	return providerMedia{}, fmt.Errorf("红果 V5 取流失败：%v；OpenHG 取流失败：%v；App 取流失败：%v；网页取流失败：%v；备用取流失败：%w", publicError(v5Err), publicError(openHGErr), publicError(nativeErr), publicError(pageErr), apiErr)
}

func (d *Downloader) resolveHongguoWebMedia(ctx context.Context, seriesID, videoID string) (providerMedia, error) {
	pageURL := hongguoBaseURL + "/player/" + url.PathEscape(seriesID) + "/" + url.PathEscape(videoID)
	body, err := d.fetchHongguoWebPage(ctx, pageURL, hongguoBaseURL+"/")
	if err != nil {
		return providerMedia{}, err
	}
	page := routerLoaderMap(parseRouterData(body), "player_", "player_page")
	if mapString(page, "vid") != videoID || mapString(page, "series_id") != seriesID {
		return providerMedia{}, fmt.Errorf("红果未返回所请求的剧集，可能仅允许网页试看；请在站点确认该集的访问权限")
	}
	info, _ := page["video_player_info"].(map[string]any)
	addresses := hongguoMediaAddresses(info)
	if len(addresses) == 0 {
		if ldURL, ldDuration, ok := parseHongguoJSONLDContent(body, seriesID, videoID); ok {
			if duration, convErr := strconv.ParseFloat(mapString(info, "duration"), 64); convErr == nil && duration > 0 {
				ldDuration = time.Duration(duration * float64(time.Second))
			}
			return providerMedia{URL: ldURL, Referer: pageURL + "/", Duration: ldDuration}, nil
		}
		return providerMedia{}, fmt.Errorf("红果该集未提供公开播放地址，可能需要登录或 App 授权；不会将试看集冒充该集下载")
	}
	duration, _ := strconv.ParseFloat(mapString(info, "duration"), 64)
	media := providerMedia{URL: addresses[0], Referer: d.providerBaseURL(sourceHongguo) + "/", Duration: time.Duration(duration * float64(time.Second))}
	for _, address := range addresses {
		variant := media
		variant.URL, variant.Variants = address, nil
		media.Variants = append(media.Variants, variant)
	}
	return media, nil
}

func hongguoDramaFromAny(v any, category string) Drama {
	m, ok := v.(map[string]any)
	if !ok {
		return Drama{}
	}
	vd, _ := m["video_data"].(map[string]any)
	if len(vd) == 0 {
		vd = m
	}
	sourceID := firstNonEmpty(mapString(vd, "series_id_str", "series_id"), mapString(m, "series_id_str", "series_id"), mapString(vd, "keyword"), mapString(m, "keyword"))
	if !hongguoNumericID.MatchString(sourceID) {
		return Drama{}
	}
	title := firstNonEmpty(mapString(vd, "series_title", "series_name", "title"), mapString(m, "series_name", "name"), sourceID)
	cover := firstNonEmpty(mapString(vd, "series_cover", "cover"), mapString(m, "series_cover"))
	intro := firstNonEmpty(mapString(vd, "series_intro", "video_desc"), mapString(m, "series_intro"))
	count := firstNonEmpty(mapString(vd, "episode_cnt"), mapString(m, "episode_cnt"))
	remark := firstNonEmpty(mapString(vd, "episode_right_text"), mapString(m, "episode_right_text"))
	releaseStatus := releaseStatusFromRemark(remark)
	if mapString(vd, "series_status") == "1" {
		releaseStatus = "finished"
	} else if mapString(vd, "series_status") == "0" {
		releaseStatus = "ongoing"
	}
	if remark == "" && count != "" {
		remark = "共" + count + "集"
	}
	tags := mapStringSlice(vd, "tags")
	for _, value := range anyList(vd["category_list"]) {
		item, _ := value.(map[string]any)
		if name := mapString(item, "name"); name != "" && !slices.Contains(tags, name) {
			tags = append(tags, name)
		}
	}
	var categories []struct {
		Name string `json:"name"`
	}
	if json.Unmarshal([]byte(mapString(vd, "category_schema")), &categories) == nil {
		for _, item := range categories {
			if item.Name != "" && !slices.Contains(tags, item.Name) {
				tags = append(tags, item.Name)
			}
		}
	}
	genre := mapString(vd, "category_name", "categoryName", "category")
	if genre == "" && len(tags) > 0 {
		genre = tags[0]
	}
	return Drama{ID: providerDramaID(sourceHongguo, sourceID), Source: sourceHongguo, SourceID: sourceID, Title: title, Name: title, Desc: intro, Intro: intro, Cover: cover, CoverURL: cover, CategoryName: firstNonEmpty(genre, category), ChannelName: "红果", Remark: remark, TotalEpisode: count, EpisodeCount: count, Tags: tags, ReleaseStatus: releaseStatus, Score: mapString(vd, "score"), Views: mapString(vd, "series_play_cnt", "play_cnt"), Heat: hongguoHeat(vd), OnlineDate: hongguoOnlineDate(vd, time.Now())}
}

func nestedMap(v any, keys ...string) map[string]any {
	cur, _ := v.(map[string]any)
	for _, key := range keys {
		if cur == nil {
			return nil
		}
		cur, _ = cur[key].(map[string]any)
	}
	return cur
}

func routerLoaderMap(data map[string]any, names ...string) map[string]any {
	loader, _ := data["loaderData"].(map[string]any)
	for _, name := range names {
		if page, _ := loader[name].(map[string]any); len(page) > 0 {
			return page
		}
	}
	for key, value := range loader {
		for _, name := range names {
			if strings.TrimSuffix(name, "$") != "" && strings.HasPrefix(key, strings.TrimSuffix(name, "$")) {
				if page, _ := value.(map[string]any); len(page) > 0 {
					return page
				}
			}
		}
	}
	return nil
}

func anyList(v any) []any {
	switch x := v.(type) {
	case []any:
		return x
	case map[string]any:
		for _, key := range []string{"list", "items", "data"} {
			if out := anyList(x[key]); len(out) > 0 {
				return out
			}
		}
	}
	return nil
}

const hongguoWebPlainUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/141.0.0.0 Safari/537.36"

func (d *Downloader) fetchHongguoWebPage(ctx context.Context, pageURL, referer string) (string, error) {
	body, err := d.fetchProviderTextWithCooldown(ctx, pageURL, referer)
	if err == nil {
		return body, nil
	}
	var block *requestBackoff
	if errors.As(err, &block) && (block.status == 403 || block.reason != "") {
		if plainURL, parseErr := url.Parse(pageURL); parseErr == nil {
			plainURL.Scheme = "http"
			if plainBody, plainErr := d.fetchPlainBrowserText(ctx, plainURL.String(), hongguoBaseURL+"/", hongguoWebPlainUA, 30*time.Second); plainErr == nil {
				return plainBody, nil
			}
		}
	}
	return "", err
}

func parseHongguoJSONLDContent(body, seriesID, videoID string) (string, time.Duration, bool) {
	marker := "/video/public/" + videoID + "/"
	idx := strings.Index(body, marker)
	if idx < 0 {
		return "", 0, false
	}
	start := strings.LastIndex(body[:idx], `"contentUrl":"`)
	if start < 0 || idx-start > 400 {
		return "", 0, false
	}
	rest := body[start+len(`"contentUrl":"`):]
	end := strings.Index(rest, `"`)
	if end <= 0 {
		return "", 0, false
	}
	rawURL := rest[:end]
	if !strings.HasPrefix(rawURL, "https://hongguoduanju.com") || !strings.Contains(rawURL, marker) {
		return "", 0, false
	}
	return rawURL, parseISO8601Duration(body, idx), true
}

func parseISO8601Duration(body string, near int) time.Duration {
	start := near - 600
	if start < 0 {
		start = 0
	}
	window := body[start:min(near+600, len(body))]
	m := regexp.MustCompile(`"duration":"PT([^"]+)"`).FindStringSubmatch(window)
	if m == nil {
		return 0
	}
	total := time.Duration(0)
	for _, part := range regexp.MustCompile(`([0-9]+)([HMS])`).FindAllStringSubmatch(m[1], -1) {
		n, err := strconv.ParseInt(part[1], 10, 64)
		if err != nil || n <= 0 {
			continue
		}
		switch part[2] {
		case "H":
			total += time.Duration(n) * time.Hour
		case "M":
			total += time.Duration(n) * time.Minute
		case "S":
			total += time.Duration(n) * time.Second
		}
	}
	return total
}

func hongguoCDNFamilyAlternates(rawURL string) []string {
	parsed, err := url.Parse(rawURL)
	if err != nil {
		return nil
	}
	host := parsed.Hostname()
	switch {
	case strings.Contains(host, "sinfonlinea"):
		return []string{strings.Replace(host, "sinfonlinea", "sinfonlineb", 1)}
	case strings.Contains(host, "sinfonlineb"):
		return []string{strings.Replace(host, "sinfonlineb", "sinfonlinea", 1)}
	case strings.Contains(host, "reading-videocdn"):
		var out []string
		for _, prefix := range []string{"v11-", "v18-", "v26-", "v31-"} {
			if strings.HasPrefix(host, prefix) {
				continue
			}
			out = append(out, prefix+strings.TrimPrefix(host, hongguoCDNVersionPrefix.FindString(host)))
		}
		return out
	}
	return nil
}

var hongguoCDNVersionPrefix = regexp.MustCompile(`^v\d+-`)

func (d *Downloader) probeHongguoCDN(ctx context.Context, rawURL string) (time.Duration, bool) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return 0, false
	}
	req.Header.Set("Range", "bytes=0-65535")
	req.Header.Set("Referer", "https://novel.snssdk.com/")
	resp, err := d.client.Do(req)
	if err != nil {
		return 0, false
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		return 0, false
	}
	start := time.Now()
	_, _ = io.Copy(io.Discard, io.LimitReader(resp.Body, 65536))
	return time.Since(start), true
}

func (d *Downloader) pickHongguoFastMedia(ctx context.Context, media providerMedia) providerMedia {
	seen := map[string]bool{media.URL: true}
	candidates := []string{media.URL}
	add := func(rawURL string) {
		if rawURL != "" && !seen[rawURL] {
			seen[rawURL] = true
			candidates = append(candidates, rawURL)
		}
	}
	for _, variant := range media.Variants {
		add(variant.URL)
	}
	for _, alternate := range hongguoCDNFamilyAlternates(media.URL) {
		add(alternate)
	}
	if len(candidates) == 1 {
		return media
	}
	type probe struct {
		url string
		lat time.Duration
		ok  bool
	}
	probes := make(chan probe, len(candidates))
	probeCtx, cancel := context.WithTimeout(ctx, 8*time.Second)
	defer cancel()
	for _, rawURL := range candidates {
		rawURL := rawURL
		go func() {
			lat, ok := d.probeHongguoCDN(probeCtx, rawURL)
			probes <- probe{url: rawURL, lat: lat, ok: ok}
		}()
	}
	bestURL := media.URL
	bestLat := time.Duration(1) << 62
	for range candidates {
		result := <-probes
		if result.ok && result.lat < bestLat {
			bestLat, bestURL = result.lat, result.url
		}
	}
	out := media
	out.URL = bestURL
	return out
}
