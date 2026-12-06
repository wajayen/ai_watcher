package core

import "context"

func newGimyaiProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchGimyaiCategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			items, more, err := engine.downloader.fetchGimyaiCatalogPage(ctx, page, category)
			return nativeProviderCatalogPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchGimyaiDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return downloader.resolveGimyaiMedia(ctx, task)
		},
	}
}
