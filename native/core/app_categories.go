package core

import (
	"context"
	"errors"
	"fmt"
	"html"
	"io"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"
	"unicode/utf8"
)

type nativeCategory struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

var nativeCategoryRequest = func(ctx context.Context, client *http.Client, req *http.Request) (*http.Response, error) {
	return client.Do(req)
}

var nativeAICategories = []nativeCategory{
	{ID: "ai-duanju", Name: "AI 短剧"},
	{ID: "ai-manju", Name: "AI 漫剧"},
}

const nativeCategoryCacheTTL = 5 * time.Minute

func nativeCatalogKey(source, category string) string {
	source = canonicalProviderSource(source)
	if category = strings.TrimSpace(category); category != "" {
		return source + "|" + category
	}
	return source
}

func validNativeCategory(source, category string) bool {
	if category == "" {
		return true
	}
	if len(category) > 128 || strings.ContainsAny(category, "|/\\\x00\r\n") {
		return false
	}
	switch source {
	case sourceHongguo:
		for _, genre := range hongguoAppGenres {
			if category == genre.key {
				return true
			}
		}
	case sourceHuangguoAI:
		return category == "ai-duanju" || category == "ai-manju"
	case sourceHuangguoVideo:
		id, err := strconv.Atoi(category)
		return err == nil && id > 0
	case sourceCloudFront:
		return strings.TrimSpace(category) == category
	case sourceHuangju:
		return category == huangjuNewestCategory || validHuangjuID(category) && !strings.HasPrefix(category, "@")
	case sourceGimyai:
		return validGimyaiCategory(category)
	case sourceMvffm:
		return validMvffmCategory(category)
	case sourceMissav:
		if category == "release" || category == "new" || category == "uncensored-leak" {
			return true
		}
		if strings.HasPrefix(category, "genre:") {
			return reMissavSlug.MatchString(strings.ToLower(strings.TrimPrefix(category, "genre:")))
		}
	}
	return false
}

func normalizeNativeCategories(source string, categories []nativeCategory) []nativeCategory {
	normalized := make([]nativeCategory, 0, len(categories))
	seen := make(map[string]bool, len(categories))
	for _, category := range categories {
		category.ID = strings.TrimSpace(category.ID)
		category.Name = strings.TrimSpace(category.Name)
		if category.ID == "" || category.ID == "all" || category.Name == "" || seen[category.ID] || !validNativeCategory(source, category.ID) {
			continue
		}
		seen[category.ID] = true
		normalized = append(normalized, category)
	}
	return normalized
}

func (engine *nativeEngine) nativeCategories(ctx context.Context, source string, force bool) ([]nativeCategory, error) {
	source = canonicalProviderSource(source)
	adapter, ok := nativeProviderForSource(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	return adapter.categoryOptions(ctx, engine, source, force)
}

func (engine *nativeEngine) nativeCategoriesUnadapted(ctx context.Context, source string, force bool) ([]nativeCategory, error) {
	source = canonicalProviderSource(source)
	all := []nativeCategory{{Name: "全部"}}
	adapter, ok := nativeProviderForSource(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	switch source {
	case sourceHuangdou:
		return all, nil
	}
	if source != sourceHuangdou {
		return engine.liveCategories(ctx, source, force)
	}
	engine.mu.Lock()
	cached := append([]nativeCategory{}, engine.categoryOptions[source]...)
	engine.mu.Unlock()
	if len(cached) > 1 && !force {
		if normalized := normalizeNativeCategories(source, cached); len(normalized) > 0 {
			return append([]nativeCategory{{Name: "全部"}}, normalized...), nil
		}
	}
	discovered, err := adapter.categories(ctx, engine, force)
	if err != nil {
		return nil, err
	}
	discovered = normalizeNativeCategories(source, discovered)
	if len(discovered) == 0 {
		return nil, errors.New("站源暂未返回有效内容分类，请稍后重试")
	}
	all = append(all, discovered...)
	engine.mu.Lock()
	if engine.categoryOptions == nil {
		engine.categoryOptions = map[string][]nativeCategory{}
	}
	engine.categoryOptions[source] = all
	engine.writeCatalogDiskLocked()
	engine.mu.Unlock()
	return all, nil
}

func (engine *nativeEngine) liveCategories(ctx context.Context, source string, force bool) ([]nativeCategory, error) {
	engine.categoryMu.Lock()
	defer engine.categoryMu.Unlock()
	engine.mu.Lock()
	cached := append([]nativeCategory(nil), engine.categoryOptions[source]...)
	checkedAt := engine.categoryCheckedAt[source]
	engine.mu.Unlock()
	if !force && len(cached) > 0 && time.Since(checkedAt) < nativeCategoryCacheTTL {
		if normalized := normalizeNativeCategories(source, cached); len(normalized) > 0 {
			return append([]nativeCategory{{Name: "全部"}}, normalized...), nil
		}
	}
	adapter, ok := nativeProviderForSource(source)
	if !ok {
		return nil, errors.New("请选择有效站源")
	}
	discovered, err := adapter.categories(ctx, engine, force)
	discovered = normalizeNativeCategories(source, discovered)
	if err != nil || len(discovered) == 0 {
		if err == nil {
			err = errors.New("站源暂未返回内容分类，请稍后重试")
		}
		engine.mu.Lock()
		delete(engine.categoryOptions, source)
		delete(engine.categoryCheckedAt, source)
		engine.writeCatalogDiskLocked()
		engine.mu.Unlock()
		return nil, err
	}
	all := append([]nativeCategory{{Name: "全部"}}, discovered...)
	engine.mu.Lock()
	if engine.categoryOptions == nil {
		engine.categoryOptions = map[string][]nativeCategory{}
	}
	if engine.categoryCheckedAt == nil {
		engine.categoryCheckedAt = map[string]time.Time{}
	}
	engine.categoryOptions[source] = all
	engine.categoryCheckedAt[source] = time.Now()
	engine.writeCatalogDiskLocked()
	engine.mu.Unlock()
	return all, nil
}

func (d *Downloader) fetchHuangguoAICategories(ctx context.Context) ([]nativeCategory, error) {
	address := d.providerBaseURL(sourceHuangguoAI) + "/"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36")
	resp, err := nativeCategoryRequest(ctx, d.client, req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		return nil, fmt.Errorf("黃果 AI 首頁 HTTP %d", resp.StatusCode)
	}
	bodyBytes, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return nil, err
	}
	body := string(bodyBytes)
	if !utf8.Valid(bodyBytes) {
		return nil, errors.New("黃果 AI 首頁編碼無效")
	}
	links := parseHuangguoAICategories(body)
	if len(links) == 0 {
		return nil, errors.New("黄果 AI 页面未返回有效分类")
	}
	valid := make([]nativeCategory, 0, len(links))
	for _, category := range links {
		endpoint := fmt.Sprintf("%s/api/videos/category/%s?sort=hot&page=1&size=1", d.providerBaseURL(sourceHuangguoAI), url.PathEscape(category.ID))
		payload, requestErr := d.fetchProviderText(ctx, endpoint, d.providerBaseURL(sourceHuangguoAI)+"/"+category.ID+"/")
		if requestErr != nil {
			continue
		}
		if len(parseHuangguoAIJSONCards([]byte(payload), endpoint, category.Name)) > 0 {
			valid = append(valid, category)
		}
	}
	if len(valid) == 0 {
		return nil, errors.New("黄果 AI 来源未返回可用分类")
	}
	return valid, nil
}

func parseHuangguoAICategories(body string) []nativeCategory {
	allowed := map[string]bool{"ai-duanju": true, "ai-manju": true}
	seen := map[string]bool{}
	var categories []nativeCategory
	for _, match := range categoryAnchorPattern.FindAllStringSubmatch(body, -1) {
		href := html.UnescapeString(extractAttr("<a "+match[1]+">", "href"))
		address, err := url.Parse(href)
		if err != nil || address.Host != "" && !strings.EqualFold(address.Host, "huangguoai.com") {
			continue
		}
		id := strings.Trim(address.Path, "/")
		if strings.Contains(id, "/") || !allowed[id] || seen[id] {
			continue
		}
		name := strings.TrimSpace(html.UnescapeString(categoryTextPattern.ReplaceAllString(match[2], "")))
		name = strings.Join(strings.Fields(name), " ")
		if name == "" || len([]rune(name)) > 24 {
			continue
		}
		seen[id] = true
		categories = append(categories, nativeCategory{ID: id, Name: name})
	}
	return categories
}

var categoryAnchorPattern = regexp.MustCompile(`(?is)<a\b([^>]*)>(.*?)</a>`)
var categoryTextPattern = regexp.MustCompile(`(?s)<[^>]*>`)

func parseHuangguoVideoCategories(body string) []nativeCategory {
	var categories []nativeCategory
	seen := map[string]bool{}
	for _, match := range categoryAnchorPattern.FindAllStringSubmatch(body, -1) {
		href := html.UnescapeString(extractAttr("<a "+match[1]+">", "href"))
		address, err := url.Parse(href)
		if err != nil || address.Path != "" && strings.TrimRight(address.Path, "/") != "/videos" {
			continue
		}
		id := address.Query().Get("category")
		name := strings.TrimSpace(html.UnescapeString(categoryTextPattern.ReplaceAllString(match[2], "")))
		if !validNativeCategory(sourceHuangguoVideo, id) || id == "" || seen[id] || name == "" || len([]rune(name)) > 24 {
			continue
		}
		seen[id] = true
		categories = append(categories, nativeCategory{ID: id, Name: name})
	}
	return categories
}

func (d *Downloader) fetchHuangguoAICatalogPage(ctx context.Context, page int, category string, categories []nativeCategory) ([]Drama, bool, error) {
	if category != "" {
		found := false
		for _, entry := range categories {
			if entry.ID == category {
				categories = []nativeCategory{entry}
				found = true
				break
			}
		}
		if !found {
			return nil, false, errors.New("黃果 AI 分類已不存在，請重新載入分類")
		}
	}
	if len(categories) == 0 {
		return nil, false, errors.New("黃果 AI 來源未返回可用分類")
	}
	type categoryResult struct {
		items []Drama
		err   error
	}
	results := make([]categoryResult, len(categories))
	slots := make(chan struct{}, 2)
	var group sync.WaitGroup
	for index, entry := range categories {
		group.Add(1)
		go func(index int, entry nativeCategory) {
			defer group.Done()
			select {
			case slots <- struct{}{}:
				defer func() { <-slots }()
			case <-ctx.Done():
				results[index].err = ctx.Err()
				return
			}
			address := fmt.Sprintf("%s/api/videos/category/%s?sort=hot&page=%d&size=24", d.providerBaseURL(sourceHuangguoAI), url.PathEscape(entry.ID), page)
			body, err := d.fetchProviderText(ctx, address, d.providerBaseURL(sourceHuangguoAI)+"/"+entry.ID+"/")
			if err == nil {
				results[index].items = parseHuangguoAIJSONCards([]byte(body), address, entry.Name)
			}
			if err != nil {
				results[index].err = fmt.Errorf("%s: %w", entry.Name, err)
			}
		}(index, entry)
	}
	group.Wait()
	var items []Drama
	var failures []error
	more := false
	for _, result := range results {
		items = append(items, result.items...)
		more = more || len(result.items) >= 24 || result.err != nil
		if result.err != nil {
			failures = append(failures, result.err)
		}
	}
	return items, more, errors.Join(failures...)
}
