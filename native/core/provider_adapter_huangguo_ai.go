package core

import (
	"context"
	"errors"
)

func newHuangguoAIProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchHuangguoAICategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			categories, err := engine.liveCategories(ctx, sourceHuangguoAI, false)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items, more, err := engine.downloader.fetchHuangguoAICatalogPage(ctx, page, category, categories[1:])
			return nativeProviderCatalogPage{Items: items, HasMore: more}, err
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchHuangguoAIDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			_, sourceID, valid := splitProviderDramaID(task.DramaID)
			if !valid {
				return providerMedia{}, errors.New("黃果 AI 劇集 ID 無效")
			}
			sequence := episodeIndex(task.Chapter.EpisodeString(task.Index), task.Index)
			if sequence < 1 {
				return providerMedia{}, errors.New("黃果 AI 集數無效")
			}
			return downloader.resolveHuangguoAIPlayback(ctx, sourceID, sequence)
		},
	}
}
