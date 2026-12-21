package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
)

func newHuangguoAIProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			return engine.downloader.fetchHuangguoAICategories(ctx)
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			categories, err := engine.liveCategories(ctx, sourceHuangguoAI, false)
			d := engine.downloader
			var items []Drama
			var more bool
			if err == nil && len(categories) < 2 {
				err = errors.New("黃果 AI 未取得分類")
			}
			if err == nil && len(categories) > 1 {
				items, more, err = d.fetchHuangguoAICatalogPage(ctx, page, category, categories[1:])
			}
			if len(items) > 0 || category != "" || !allowAIFallback(ctx, err) || (page > 1 && err == nil && len(categories) > 1) {
				return nativeProviderCatalogPage{Items: items, HasMore: more}, err
			}
			base := d.providerBaseURL(sourceHuangguoAI)
			address := fmt.Sprintf("%s/api/videos?page=%d&size=24", base, page)
			body, apiErr := d.fetchProviderText(ctx, address, base+"/")
			if apiErr != nil {
				return nativeProviderCatalogPage{}, errors.Join(err, apiErr)
			}
			var result struct {
				Status int
				Data   struct{ Items []map[string]any }
			}
			if json.Unmarshal([]byte(body), &result) != nil || result.Status != 1 || result.Data.Items == nil {
				return nativeProviderCatalogPage{}, errors.Join(err, errors.New("黃果 AI 備援目錄格式異常"))
			}
			for _, row := range result.Data.Items {
				if item, ok := dramaFromAIMap(row, address, ""); ok {
					items = append(items, item)
				}
			}
			if len(items) == 0 && (page == 1 || len(result.Data.Items) > 0) {
				return nativeProviderCatalogPage{}, errors.Join(err, errors.New("黃果 AI 備援目錄沒有可用劇集"))
			}
			return nativeProviderCatalogPage{Items: items, HasMore: len(result.Data.Items) >= 24}, nil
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
