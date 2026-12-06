package core

import (
	"context"
	"fmt"
	"net/url"
)

func newHuangguoVideoProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
			address := engine.downloader.providerBaseURL(sourceHuangguoVideo) + "/videos"
			body, err := engine.downloader.fetchProviderText(ctx, address, engine.downloader.providerBaseURL(sourceHuangguoVideo)+"/")
			if err != nil {
				return nil, err
			}
			return parseHuangguoVideoCategories(body), nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			d := engine.downloader
			address := fmt.Sprintf("%s/videos?page=%d", d.providerBaseURL(sourceHuangguoVideo), page)
			if category != "" {
				address += "&category=" + url.QueryEscape(category)
			}
			body, err := d.fetchProviderText(ctx, address, d.providerBaseURL(sourceHuangguoVideo)+"/")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseHuangguoVideoCards(body, address)
			return nativeProviderCatalogPage{Items: items, HasMore: len(items) >= 20}, nil
		},
		detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			drama, chapters, err := downloader.fetchHuangguoVideoDetail(ctx, sourceID)
			return drama.DisplayTitle(), drama, chapters, err
		},
		playback: func(_ context.Context, downloader *Downloader, task Task) (providerMedia, error) {
			return providerMedia{
				URL: task.Chapter.VideoURL,
				Referer: firstNonEmpty(task.Chapter.Referer,
					downloader.providerBaseURL(sourceHuangguoVideo)+"/"),
			}, nil
		},
	}
}
