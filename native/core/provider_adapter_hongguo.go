package core

import (
	"context"
	"strconv"
	"strings"
)

func newHongguoProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchHongguoCategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			engine.mu.Lock()
			known := make(map[string]bool, len(engine.catalogs[nativeCatalogKey(sourceHongguo, category)]))
			for _, drama := range engine.catalogs[nativeCatalogKey(sourceHongguo, category)] {
				known[drama.ID] = true
			}
			engine.mu.Unlock()
			ctx = context.WithValue(ctx, libraryKnownKey{}, known)
			if page > 1 {
				ctx = context.WithValue(ctx, libraryMoreKey{}, true)
			}
			items, err := engine.downloader.fetchHongguoAppCatalogCategory(ctx, category)
			state := engine.downloader.hongguoCatalogSnapshot()
			hasMore := hongguoCatalogHasMore(state)
			if category != "" && state != nil {
				hasMore = !state.Feeds["category:"+category].Exhausted
			}
			if len(items) == 0 && err != nil && ctx.Err() == nil && (category == "" || category == "short_play") {
				var totalPages int
				items, totalPages, err = engine.downloader.fetchHongguoCategoryPage(ctx, "real-drama?page="+strconv.Itoa(page), "真人剧")
				hasMore = page < totalPages
			}
			return nativeProviderCatalogPage{Items: items, HasMore: hasMore, Hongguo: state}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			title, chapters, err := downloader.fetchHongguoChapters(ctx, sourceID)
			if err == nil {
				return title, Drama{}, chapters, nil
			}
			if fallbackTitle, fallbackChapters, ferr := downloader.hongguoFallbackDetail(ctx, sourceID); ferr == nil && len(fallbackChapters) > 0 {
				return fallbackTitle, Drama{}, fallbackChapters, nil
			}
			return title, Drama{}, chapters, err
		},
		searchSuggestions: true,
		search: func(ctx context.Context, engine *nativeEngine, query string, _ int) (nativeProviderSearchPage, error) {
			entry, err := engine.downloader.searchHongguoDramas(ctx, query)
			if len(entry.Dramas) == 0 {
				if cached := engine.hongguoCatalogSearchMatches(query); len(cached) > 0 {
					entry.Dramas = cached
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果综合搜索接口不可用，已改用本地剧库缓存名称匹配")
				}
			}
			if len(entry.Dramas) == 0 {
				if fallback, ferr := engine.downloader.hongguoFallbackHemaSearch(ctx, query); ferr == nil && len(fallback) > 0 {
					entry.Dramas = fallback
					entry.Limited = true
					entry.Warning = appendHongguoSearchWarning(entry.Warning, "红果搜索不可用，已改用河马短剧备用搜索按名称匹配")
				}
			}
			return nativeProviderSearchPage{Items: entry.Dramas, Warning: entry.Warning, Limited: entry.Limited}, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			if strings.HasPrefix(task.Chapter.VideoURL, "hongguo-cenc://") {
				media, err := downloader.resolveHongguoMedia(ctx, task)
				if err == nil {
					return media, nil
				}
				if fallback, ferr := downloader.hongguoFallbackPlayback(ctx, task); ferr == nil {
					return fallback, nil
				}
				return providerMedia{}, err
			}
			return providerMedia{
				URL: task.Chapter.VideoURL,
				Referer: firstNonEmpty(task.Chapter.Referer,
					downloader.providerBaseURL(sourceHongguo)+"/"),
			}, nil
		},
	}
}
