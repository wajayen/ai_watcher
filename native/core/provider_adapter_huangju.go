package core

import "context"

func newHuangjuProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchHuangjuCategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			items, more, err := engine.downloader.fetchHuangjuCatalogPage(ctx, page, category, "")
			return nativeProviderCatalogPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchHuangjuDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		pagedSearch: true,
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			items, more, err := engine.downloader.fetchHuangjuCatalogPage(ctx, page, "", query)
			return nativeProviderSearchPage{Items: items, HasMore: more}, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return downloader.resolveHuangjuMedia(ctx, task)
		},
	}
}
