package core

import "context"

func newMvffmProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchMvffmCategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			items, more, err := engine.downloader.fetchMvffmCatalogPage(ctx, page, category)
			return nativeProviderCatalogPage{Items: items, HasMore: more}, err
		},
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			items, more, err := engine.downloader.searchMvffm(ctx, query, page)
			return nativeProviderSearchPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchMvffmDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return downloader.resolveMvffmMedia(ctx, task)
		},
	}
}
