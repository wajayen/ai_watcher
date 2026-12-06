package core

import "context"

func newCloudFrontProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			var tabs legacyTabList
			if err := engine.downloader.fetchAPI(ctx, "/api/app/playlet-tab/all", nil, &tabs); err != nil {
				return nil, err
			}
			categories := make([]nativeCategory, 0, len(tabs))
			for _, tab := range tabs {
				if validNativeCategory(sourceCloudFront, tab.ID) && tab.ID != "" && tab.Name != "" {
					categories = append(categories, nativeCategory{ID: tab.ID, Name: tab.Name})
				}
			}
			return categories, nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			items, more, err := engine.downloader.fetchLegacyCatalogCategoryPage(ctx, page, category)
			return nativeProviderCatalogPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchLegacyDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return downloader.resolveLegacyMedia(ctx, task)
		},
	}
}
