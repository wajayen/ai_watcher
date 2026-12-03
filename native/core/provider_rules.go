package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
)

const (
	ruleSourcePrefix   = "rule:"
	ruleSourcesMaxFile = 2 * 1024 * 1024
	ruleSourcesMaxList = 100
)

var reRuleSlug = regexp.MustCompile(`[^a-z0-9_-]+`)

type RuleCategory struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

type RuleQueryStep struct {
	URL     string            `json:"url"`
	Method  string            `json:"method,omitempty"`
	Headers map[string]string `json:"headers,omitempty"`
	Mode    string            `json:"mode,omitempty"`
	Items   string            `json:"items,omitempty"`
	Fields  map[string]string `json:"fields,omitempty"`
	HasMore string            `json:"hasMore,omitempty"`
}

type RuleResolveStep struct {
	URL      string            `json:"url,omitempty"`
	Method   string            `json:"method,omitempty"`
	Headers  map[string]string `json:"headers,omitempty"`
	Mode     string            `json:"mode,omitempty"`
	VideoURL string            `json:"videoUrl,omitempty"`
	Referer  string            `json:"referer,omitempty"`
}

type RuleSource struct {
	ID              string            `json:"id"`
	Name            string            `json:"name"`
	Description     string            `json:"description,omitempty"`
	BaseURL         string            `json:"baseUrl"`
	Enabled         bool              `json:"enabled"`
	SubscriptionURL string            `json:"subscriptionUrl,omitempty"`
	Headers         map[string]string `json:"headers,omitempty"`
	Categories      []RuleCategory    `json:"categories,omitempty"`
	Catalog         RuleQueryStep     `json:"catalog"`
	Search          RuleQueryStep     `json:"search,omitempty"`
	Chapters        RuleQueryStep     `json:"chapters"`
	Resolve         RuleResolveStep   `json:"resolve,omitempty"`
}

type RuleSourceSummary struct {
	ID              string `json:"id"`
	Name            string `json:"name"`
	Description     string `json:"description"`
	BaseURL         string `json:"baseUrl"`
	Enabled         bool   `json:"enabled"`
	OnlineSearch    bool   `json:"onlineSearch"`
	SubscriptionURL string `json:"subscriptionUrl,omitempty"`
}

type ruleSourceRegistry struct {
	mu      sync.RWMutex
	path    string
	sources map[string]RuleSource
	order   []string
}

func newRuleSourceRegistry(directory string) *ruleSourceRegistry {
	reg := &ruleSourceRegistry{
		path:    filepath.Join(directory, "rule_sources.json"),
		sources: map[string]RuleSource{},
	}
	reg.load()
	return reg
}

func isRuleSourceID(source string) bool {
	return strings.HasPrefix(strings.ToLower(strings.TrimSpace(source)), ruleSourcePrefix)
}

func normalizeRuleSourceID(raw, fallbackName string) string {
	s := strings.ToLower(strings.TrimSpace(raw))
	s = strings.TrimPrefix(s, ruleSourcePrefix)
	s = reRuleSlug.ReplaceAllString(s, "-")
	s = strings.Trim(s, "-")
	if s == "" {
		s = reRuleSlug.ReplaceAllString(strings.ToLower(strings.TrimSpace(fallbackName)), "-")
		s = strings.Trim(s, "-")
	}
	if s == "" {
		return ""
	}
	return ruleSourcePrefix + s
}

func (r *ruleSourceRegistry) load() {
	if r == nil || r.path == "" {
		return
	}
	info, err := os.Stat(r.path)
	if err != nil || info.Size() > ruleSourcesMaxFile {
		return
	}
	body, err := os.ReadFile(r.path)
	if err != nil {
		return
	}
	var list []RuleSource
	if json.Unmarshal(body, &list) != nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	r.sources = map[string]RuleSource{}
	r.order = nil
	for _, src := range list {
		if norm, ok := sanitizeRuleSource(src); ok {
			if _, exists := r.sources[norm.ID]; !exists {
				r.order = append(r.order, norm.ID)
			}
			r.sources[norm.ID] = norm
		}
	}
}

func (r *ruleSourceRegistry) saveLocked() error {
	list := make([]RuleSource, 0, len(r.order))
	for _, id := range r.order {
		if src, ok := r.sources[id]; ok {
			list = append(list, src)
		}
	}
	body, err := json.MarshalIndent(list, "", "  ")
	if err != nil {
		return err
	}
	if len(body) > ruleSourcesMaxFile {
		return errors.New("規則配置超過大小上限")
	}
	return writeNativeCacheFile(r.path, body)
}

func sanitizeRuleSource(src RuleSource) (RuleSource, bool) {
	src.Name = strings.TrimSpace(src.Name)
	src.BaseURL = strings.TrimRight(strings.TrimSpace(src.BaseURL), "/")
	if src.Name == "" || !isProviderHTTPMediaURL(src.BaseURL) {
		return RuleSource{}, false
	}
	src.ID = normalizeRuleSourceID(src.ID, src.Name)
	if src.ID == "" {
		return RuleSource{}, false
	}
	if src.Description == "" {
		src.Description = "自訂規則站源"
	}
	return src, true
}

func (r *ruleSourceRegistry) get(id string) (RuleSource, bool) {
	if r == nil {
		return RuleSource{}, false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	src, ok := r.sources[strings.ToLower(strings.TrimSpace(id))]
	return src, ok && src.Enabled
}

func (r *ruleSourceRegistry) has(id string) bool {
	if r == nil {
		return false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	_, ok := r.sources[strings.ToLower(strings.TrimSpace(id))]
	return ok
}

func (r *ruleSourceRegistry) list() []RuleSourceSummary {
	if r == nil {
		return nil
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	out := make([]RuleSourceSummary, 0, len(r.order))
	for _, id := range r.order {
		src, ok := r.sources[id]
		if !ok {
			continue
		}
		out = append(out, RuleSourceSummary{
			ID:              src.ID,
			Name:            src.Name,
			Description:     src.Description,
			BaseURL:         src.BaseURL,
			Enabled:         src.Enabled,
			OnlineSearch:    strings.TrimSpace(src.Search.URL) != "",
			SubscriptionURL: src.SubscriptionURL,
		})
	}
	return out
}

func parseRuleSourcePayload(raw []byte, subscriptionURL string) ([]RuleSource, error) {
	raw = []byte(strings.TrimSpace(string(raw)))
	if len(raw) == 0 {
		return nil, errors.New("規則內容為空")
	}
	var candidates []RuleSource
	switch raw[0] {
	case '[':
		if err := json.Unmarshal(raw, &candidates); err != nil {
			return nil, fmt.Errorf("規則陣列格式錯誤: %w", err)
		}
	case '{':
		var wrapper struct {
			Sources []RuleSource `json:"sources"`
		}
		if err := json.Unmarshal(raw, &wrapper); err == nil && len(wrapper.Sources) > 0 {
			candidates = wrapper.Sources
		} else {
			var single RuleSource
			if err := json.Unmarshal(raw, &single); err != nil {
				return nil, fmt.Errorf("規則物件格式錯誤: %w", err)
			}
			candidates = []RuleSource{single}
		}
	default:
		return nil, errors.New("規則必須為 JSON 物件或陣列")
	}
	var valid []RuleSource
	for _, c := range candidates {
		if subscriptionURL != "" && c.SubscriptionURL == "" {
			c.SubscriptionURL = subscriptionURL
		}
		if !c.Enabled {
			c.Enabled = true
		}
		if norm, ok := sanitizeRuleSource(c); ok {
			valid = append(valid, norm)
		}
	}
	if len(valid) == 0 {
		return nil, errors.New("未找到有效的規則站源（需包含 name 與 http/https baseUrl）")
	}
	return valid, nil
}

func (r *ruleSourceRegistry) upsert(items []RuleSource) (int, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	added := 0
	for _, src := range items {
		if _, exists := r.sources[src.ID]; !exists {
			if len(r.order) >= ruleSourcesMaxList {
				return added, errors.New("自訂規則數量已達上限")
			}
			r.order = append(r.order, src.ID)
			added++
		}
		r.sources[src.ID] = src
	}
	if err := r.saveLocked(); err != nil {
		return 0, err
	}
	return len(items), nil
}

func (r *ruleSourceRegistry) setEnabled(id string, enabled bool) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	key := strings.ToLower(strings.TrimSpace(id))
	src, ok := r.sources[key]
	if !ok {
		return errors.New("找不到指定的規則站源")
	}
	src.Enabled = enabled
	r.sources[key] = src
	return r.saveLocked()
}

func (r *ruleSourceRegistry) remove(id string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	key := strings.ToLower(strings.TrimSpace(id))
	if _, ok := r.sources[key]; !ok {
		return errors.New("找不到指定的規則站源")
	}
	delete(r.sources, key)
	filtered := r.order[:0]
	for _, existing := range r.order {
		if existing != key {
			filtered = append(filtered, existing)
		}
	}
	r.order = filtered
	return r.saveLocked()
}

func (d *Downloader) fetchRuleText(ctx context.Context, rawURL, method string, headers map[string]string) (string, string, error) {
	if !isProviderHTTPMediaURL(rawURL) {
		return "", "", errors.New("規則請求網址無效")
	}
	if method == "" {
		method = http.MethodGet
	}
	req, err := http.NewRequestWithContext(ctx, strings.ToUpper(method), rawURL, nil)
	if err != nil {
		return "", "", err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36")
	for k, v := range headers {
		if strings.TrimSpace(k) != "" {
			req.Header.Set(k, v)
		}
	}
	client := d.client
	if client == nil {
		client = &http.Client{Timeout: providerTimeout}
	}
	resp, err := client.Do(req)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 400 {
		return "", "", fmt.Errorf("站源回應 HTTP %d", resp.StatusCode)
	}
	body, err := io.ReadAll(io.LimitReader(resp.Body, providerMaxBodyBytes))
	if err != nil {
		return "", "", err
	}
	finalURL := rawURL
	if resp.Request != nil && resp.Request.URL != nil {
		finalURL = resp.Request.URL.String()
	}
	return string(body), finalURL, nil
}

func applyRuleTemplate(tpl string, vars map[string]string) string {
	out := tpl
	for k, v := range vars {
		out = strings.ReplaceAll(out, "{"+k+"}", v)
	}
	return out
}

func mergeRuleHeaders(base, extra map[string]string) map[string]string {
	merged := map[string]string{}
	for k, v := range base {
		merged[k] = v
	}
	for k, v := range extra {
		merged[k] = v
	}
	return merged
}

func jsonPathValue(root any, path string) any {
	path = strings.TrimSpace(path)
	if path == "" || path == "." {
		return root
	}
	cur := root
	for _, seg := range strings.Split(path, ".") {
		if seg == "" {
			continue
		}
		switch typed := cur.(type) {
		case map[string]any:
			cur = typed[seg]
		case []any:
			idx, err := strconv.Atoi(seg)
			if err != nil || idx < 0 || idx >= len(typed) {
				return nil
			}
			cur = typed[idx]
		default:
			return nil
		}
	}
	return cur
}

func jsonPathString(root any, path string) string {
	v := jsonPathValue(root, path)
	switch x := v.(type) {
	case nil:
		return ""
	case string:
		return strings.TrimSpace(x)
	case float64:
		if x == float64(int64(x)) {
			return strconv.FormatInt(int64(x), 10)
		}
		return strconv.FormatFloat(x, 'f', -1, 64)
	case bool:
		return strconv.FormatBool(x)
	default:
		return strings.TrimSpace(fmt.Sprint(x))
	}
}

func extractRuleRecords(body, finalURL string, step RuleQueryStep) ([]map[string]string, bool, error) {
	mode := strings.ToLower(strings.TrimSpace(step.Mode))
	if mode == "" {
		if strings.HasPrefix(strings.TrimSpace(body), "{") || strings.HasPrefix(strings.TrimSpace(body), "[") {
			mode = "json"
		} else {
			mode = "regex"
		}
	}
	if mode == "json" {
		var root any
		if err := json.Unmarshal([]byte(body), &root); err != nil {
			return nil, false, fmt.Errorf("解析 JSON 失敗: %w", err)
		}
		rawItems := jsonPathValue(root, step.Items)
		slice, ok := rawItems.([]any)
		if !ok {
			return nil, false, nil
		}
		out := make([]map[string]string, 0, len(slice))
		for _, item := range slice {
			row := map[string]string{}
			for field, expr := range step.Fields {
				row[field] = jsonPathString(item, expr)
			}
			out = append(out, row)
		}
		hasMore := len(out) >= 20
		if step.HasMore != "" {
			val := strings.ToLower(jsonPathString(root, step.HasMore))
			if val == "true" || val == "1" {
				hasMore = true
			} else if val == "false" || val == "0" || val == "" {
				hasMore = false
			}
		}
		return out, hasMore, nil
	}

	if strings.TrimSpace(step.Items) == "" {
		return nil, false, errors.New("正則規則缺少 items 表示式")
	}
	re, err := regexp.Compile(step.Items)
	if err != nil {
		return nil, false, fmt.Errorf("規則正則無效: %w", err)
	}
	matches := re.FindAllStringSubmatch(body, -1)
	names := re.SubexpNames()
	out := make([]map[string]string, 0, len(matches))
	for _, m := range matches {
		groups := map[string]string{}
		for i, val := range m {
			groups[strconv.Itoa(i)] = val
			if i < len(names) && names[i] != "" {
				groups[names[i]] = val
			}
		}
		row := map[string]string{}
		if len(step.Fields) == 0 {
			for k, v := range groups {
				row[k] = cleanText(v)
			}
		} else {
			for field, tpl := range step.Fields {
				val := tpl
				for k, v := range groups {
					val = strings.ReplaceAll(val, "$"+k, v)
					val = strings.ReplaceAll(val, "{"+k+"}", v)
				}
				if field == "url" || field == "cover" {
					val = resolveProviderURL(finalURL, val)
				} else {
					val = cleanText(val)
				}
				row[field] = val
			}
		}
		out = append(out, row)
	}
	hasMore := len(out) >= 20
	if step.HasMore != "" {
		if hre, herr := regexp.Compile(step.HasMore); herr == nil {
			hasMore = hre.MatchString(body)
		}
	}
	return out, hasMore, nil
}

func (d *Downloader) fetchRuleCatalog(ctx context.Context, src RuleSource, page int, category string) ([]Drama, bool, error) {
	if strings.TrimSpace(src.Catalog.URL) == "" {
		return nil, false, errors.New("規則未定義目錄位址")
	}
	target := applyRuleTemplate(src.Catalog.URL, map[string]string{
		"baseUrl":  src.BaseURL,
		"category": url.QueryEscape(category),
		"page":     strconv.Itoa(page),
	})
	headers := mergeRuleHeaders(src.Headers, src.Catalog.Headers)
	body, finalURL, err := d.fetchRuleText(ctx, target, src.Catalog.Method, headers)
	if err != nil {
		return nil, false, err
	}
	rows, hasMore, err := extractRuleRecords(body, finalURL, src.Catalog)
	if err != nil {
		return nil, false, err
	}
	items := make([]Drama, 0, len(rows))
	for _, row := range rows {
		sid := cleanID(row["id"])
		title := strings.TrimSpace(row["title"])
		if sid == "" || title == "" {
			continue
		}
		ep, _ := strconv.Atoi(row["episodes"])
		items = append(items, Drama{
			ID:       providerDramaID(src.ID, sid),
			Source:   src.ID,
			SourceID: sid,
			Title:    title,
			Desc:     strings.TrimSpace(row["description"]),
			Cover:    resolveProviderURL(finalURL, row["cover"]),
			Episodes: ep,
			Category: firstNonEmpty(row["category"], category),
		})
	}
	return items, hasMore, nil
}

func (d *Downloader) searchRuleSource(ctx context.Context, src RuleSource, query string, page int) ([]Drama, bool, error) {
	if strings.TrimSpace(src.Search.URL) == "" {
		return nil, false, nil
	}
	target := applyRuleTemplate(src.Search.URL, map[string]string{
		"baseUrl": src.BaseURL,
		"query":   url.QueryEscape(query),
		"page":    strconv.Itoa(page),
	})
	headers := mergeRuleHeaders(src.Headers, src.Search.Headers)
	body, finalURL, err := d.fetchRuleText(ctx, target, src.Search.Method, headers)
	if err != nil {
		return nil, false, err
	}
	rows, hasMore, err := extractRuleRecords(body, finalURL, src.Search)
	if err != nil {
		return nil, false, err
	}
	items := make([]Drama, 0, len(rows))
	for _, row := range rows {
		sid := cleanID(row["id"])
		title := strings.TrimSpace(row["title"])
		if sid == "" || title == "" {
			continue
		}
		ep, _ := strconv.Atoi(row["episodes"])
		items = append(items, Drama{
			ID:       providerDramaID(src.ID, sid),
			Source:   src.ID,
			SourceID: sid,
			Title:    title,
			Desc:     strings.TrimSpace(row["description"]),
			Cover:    resolveProviderURL(finalURL, row["cover"]),
			Episodes: ep,
			Category: strings.TrimSpace(row["category"]),
		})
	}
	return items, hasMore, nil
}

func (d *Downloader) fetchRuleChapters(ctx context.Context, src RuleSource, sourceID string) (string, []Chapter, error) {
	if strings.TrimSpace(src.Chapters.URL) == "" {
		return "", nil, errors.New("規則未定義分集位址")
	}
	target := applyRuleTemplate(src.Chapters.URL, map[string]string{
		"baseUrl": src.BaseURL,
		"id":      url.PathEscape(sourceID),
	})
	headers := mergeRuleHeaders(src.Headers, src.Chapters.Headers)
	body, finalURL, err := d.fetchRuleText(ctx, target, src.Chapters.Method, headers)
	if err != nil {
		return "", nil, err
	}
	rows, _, err := extractRuleRecords(body, finalURL, src.Chapters)
	if err != nil {
		return "", nil, err
	}
	chapters := make([]Chapter, 0, len(rows))
	for i, row := range rows {
		key := cleanID(firstNonEmpty(row["key"], strconv.Itoa(i+1)))
		title := firstNonEmpty(row["title"], fmt.Sprintf("第%d集", i+1))
		idx := episodeIndex(firstNonEmpty(row["index"], title), i+1)
		playURL := resolveProviderURL(finalURL, row["url"])
		chapters = append(chapters, Chapter{
			ID:             providerChapterID(src.ID, sourceID, key),
			Source:         src.ID,
			Title:          title,
			VideoURL:       playURL,
			PageURL:        playURL,
			Referer:        finalURL,
			CurrentEpisode: rawEpisode(idx),
		})
	}
	sortProviderChapters(chapters)
	return extractPageTitle(body), chapters, nil
}

func (d *Downloader) resolveRuleMedia(ctx context.Context, src RuleSource, task Task) (providerMedia, error) {
	chapter := task.Chapter
	referer := firstNonEmpty(src.Resolve.Referer, chapter.Referer, src.BaseURL+"/")
	rawPlay := firstNonEmpty(chapter.VideoURL, chapter.PageURL)
	mode := strings.ToLower(strings.TrimSpace(src.Resolve.Mode))
	if mode == "" || mode == "direct" {
		if isProviderHTTPMediaURL(rawPlay) && (strings.Contains(strings.ToLower(rawPlay), ".m3u8") || strings.Contains(strings.ToLower(rawPlay), ".mp4")) {
			return d.finalizeRuleMedia(ctx, rawPlay, referer)
		}
		if strings.TrimSpace(src.Resolve.VideoURL) == "" {
			return d.finalizeRuleMedia(ctx, rawPlay, referer)
		}
	}
	target := rawPlay
	if strings.TrimSpace(src.Resolve.URL) != "" {
		target = applyRuleTemplate(src.Resolve.URL, map[string]string{
			"baseUrl": src.BaseURL,
			"url":     rawPlay,
		})
	}
	headers := mergeRuleHeaders(src.Headers, src.Resolve.Headers)
	body, finalURL, err := d.fetchRuleText(ctx, target, src.Resolve.Method, headers)
	if err != nil {
		return providerMedia{}, err
	}
	var mediaURL string
	if mode == "json" {
		var root any
		if err := json.Unmarshal([]byte(body), &root); err != nil {
			return providerMedia{}, fmt.Errorf("解析播放 JSON 失敗: %w", err)
		}
		mediaURL = resolveProviderURL(finalURL, jsonPathString(root, src.Resolve.VideoURL))
	} else {
		pattern := src.Resolve.VideoURL
		if pattern == "" {
			mediaURL = firstNonEmpty(parseAIVideoURL(body, finalURL), parseDataHLS(body, finalURL))
		} else if re, rerr := regexp.Compile(pattern); rerr == nil {
			if m := re.FindStringSubmatch(body); len(m) > 1 {
				mediaURL = resolveProviderURL(finalURL, m[1])
			} else if len(m) == 1 {
				mediaURL = resolveProviderURL(finalURL, m[0])
			}
		} else {
			return providerMedia{}, fmt.Errorf("播放正則無效: %w", rerr)
		}
	}
	if !isProviderHTTPMediaURL(mediaURL) {
		return providerMedia{}, fmt.Errorf("%s 未解析到有效播放地址", src.Name)
	}
	return d.finalizeRuleMedia(ctx, mediaURL, firstNonEmpty(src.Resolve.Referer, finalURL))
}

func (d *Downloader) finalizeRuleMedia(ctx context.Context, mediaURL, referer string) (providerMedia, error) {
	if !isProviderHTTPMediaURL(mediaURL) {
		return providerMedia{}, errors.New("播放地址無效")
	}
	media := providerMedia{URL: mediaURL, Referer: referer}
	parsed, _ := url.Parse(mediaURL)
	if parsed != nil && strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") {
		playlist, finalURL, err := d.fetchMediaPlaylist(ctx, mediaURL, referer)
		if err != nil {
			return providerMedia{}, fmt.Errorf("獲取播放列表失敗: %w", err)
		}
		if !strings.HasPrefix(strings.TrimSpace(strings.TrimPrefix(playlist, "\ufeff")), "#EXTM3U") {
			return providerMedia{}, errors.New("站點未返回有效 M3U8")
		}
		if duration := m3u8Duration(playlist); duration > 0 {
			media.Duration = duration
		}
		media.Playlist = playlist
		media.URL = finalURL
	}
	return media, nil
}
