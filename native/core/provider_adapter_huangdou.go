package core

import (
	"context"
	"errors"
	"strconv"
)

func newHuangdouProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return []nativeCategory{}, nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, _ string) (nativeProviderCatalogPage, error) {
			client := newHuangdouAPIClient(engine.downloader)
			var decoded any
			err := client.call(ctx, "/drama/list", map[string]any{"page": strconv.Itoa(page), "page_size": "30"}, &decoded)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			rows := huangdouList(decoded)
			items := make([]Drama, 0, len(rows))
			for _, row := range rows {
				if drama := huangdouDramaFromMap(row); drama.ID != "" {
					items = append(items, drama)
				}
			}
			return nativeProviderCatalogPage{Items: items, HasMore: len(rows) >= 30}, nil
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			title, chapters, err := downloader.fetchHuangdouChapters(ctx, sourceID)
			return title, Drama{}, chapters, err
		},
		playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			_, sourceID, valid := splitProviderDramaID(task.DramaID)
			if !valid {
				return providerMedia{}, errors.New("黃豆劇集 ID 無效")
			}
			sequence, err := strconv.Atoi(task.Chapter.EpisodeString(task.Index))
			if err != nil || sequence < 1 {
				return providerMedia{}, errors.New("黃豆集數無效")
			}
			client := newHuangdouAPIClient(downloader)
			media, err := downloader.resolveHuangdouPlayback(ctx, client, sourceID, sequence)
			if err != nil {
				return providerMedia{}, err
			}
			media.Referer = client.host + "/"
			return media, nil
		},
	}
}
