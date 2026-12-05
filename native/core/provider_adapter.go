package core

import (
	"context"
	"errors"
	"fmt"
	"net/url"
	"strconv"
	"strings"
	"sync"
)

type nativeProviderCatalogPage struct {
	Items   []Drama
	HasMore bool
	Hongguo *hongguoCatalogState
}

type nativeProviderSearchPage struct {
	Items   []Drama
	HasMore bool
	Warning string
	Limited bool
}

type nativeProviderAdapter struct {
	source     string
	categories func(context.Context, *nativeEngine, bool) ([]nativeCategory, error)
	catalog    func(context.Context, *nativeEngine, int, string) (nativeProviderCatalogPage, error)
	search     func(context.Context, *nativeEngine, string, int) (nativeProviderSearchPage, error)
	detail     func(context.Context, *Downloader, string) (string, Drama, []Chapter, error)
	playback   func(context.Context, *Downloader, Task) (providerMedia, error)
}

var nativeProviderAdapterOnce sync.Once
var nativeProviderAdapters map[string]nativeProviderAdapter

func buildNativeProviderAdapters() map[string]nativeProviderAdapter {
	adapters := map[string]nativeProviderAdapter{
		sourceHongguo: {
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
				return title, Drama{}, chapters, err
			},
			search: func(ctx context.Context, engine *nativeEngine, query string, _ int) (nativeProviderSearchPage, error) {
				entry, err := engine.downloader.searchHongguoDramas(ctx, query)
				return nativeProviderSearchPage{Items: entry.Dramas, Warning: entry.Warning, Limited: entry.Limited}, err
			},
			playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
				if strings.HasPrefix(task.Chapter.VideoURL, "hongguo-cenc://") {
					return downloader.resolveHongguoMedia(ctx, task)
				}
				return providerMedia{
					URL: task.Chapter.VideoURL,
					Referer: firstNonEmpty(task.Chapter.Referer,
						downloader.providerBaseURL(sourceHongguo)+"/"),
				}, nil
			},
		},
		sourceHuangdou: {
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
		},
		sourceHuangguoAI: {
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
		},
		sourceHuangguoVideo: {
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
		},
		sourceHuangju: {
			catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
				items, more, err := engine.downloader.fetchHuangjuCatalogPage(ctx, page, category, "")
				return nativeProviderCatalogPage{Items: items, HasMore: more}, err
			},
			detail: func(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
				drama, chapters, err := downloader.fetchHuangjuDetail(ctx, sourceID)
				return drama.DisplayTitle(), drama, chapters, err
			},
			search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
				items, more, err := engine.downloader.fetchHuangjuCatalogPage(ctx, page, "", query)
				return nativeProviderSearchPage{Items: items, HasMore: more}, err
			},
			playback: func(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
				return downloader.resolveHuangjuMedia(ctx, task)
			},
		},
		sourceCloudFront: {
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
		},
	}
	for source, adapter := range adapters {
		providerSource := source
		adapter.source = source
		switch source {
		case sourceHongguo:
			adapter.categories = func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
				return engine.downloader.fetchHongguoCategories(ctx)
			}
		case sourceHuangguoAI:
			adapter.categories = func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
				return engine.downloader.fetchHuangguoAICategories(ctx)
			}
		case sourceCloudFront:
			adapter.categories = func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
				var tabs legacyTabList
				if err := engine.downloader.fetchAPI(ctx, "/api/app/playlet-tab/all", nil, &tabs); err != nil {
					return nil, err
				}
				categories := make([]nativeCategory, 0, len(tabs))
				for _, tab := range tabs {
					if validNativeCategory(providerSource, tab.ID) && tab.ID != "" && tab.Name != "" {
						categories = append(categories, nativeCategory{ID: tab.ID, Name: tab.Name})
					}
				}
				return categories, nil
			}
		case sourceHuangguoVideo:
			adapter.categories = func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
				address := engine.downloader.providerBaseURL(providerSource) + "/videos"
				body, err := engine.downloader.fetchProviderText(ctx, address, engine.downloader.providerBaseURL(providerSource)+"/")
				if err != nil {
					return nil, err
				}
				return parseHuangguoVideoCategories(body), nil
			}
		case sourceHuangju:
			adapter.categories = func(ctx context.Context, engine *nativeEngine, _ bool) ([]nativeCategory, error) {
				return engine.downloader.fetchHuangjuCategories(ctx)
			}
		case sourceHuangdou:
			adapter.categories = func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
				return []nativeCategory{}, nil
			}
		}
		adapters[source] = adapter
	}
	return adapters
}

func (adapter nativeProviderAdapter) categoryOptions(ctx context.Context, engine *nativeEngine, source string, force bool) ([]nativeCategory, error) {
	if adapter.categories == nil {
		return nil, newNativeProviderError(source, "分類", errors.New("站源不支援內容分類"))
	}
	categories, err := engine.nativeCategoriesUnadapted(ctx, adapter.source, force)
	return categories, newNativeProviderError(source, "分類", err)
}

func (adapter nativeProviderAdapter) resolvePlayback(ctx context.Context, downloader *Downloader, task Task) (providerMedia, error) {
	if adapter.playback == nil {
		return providerMedia{}, errors.New("站源不支援播放解析")
	}
	media, err := adapter.playback(ctx, downloader, task)
	return media, newNativeProviderError(adapter.source, "播放", err)
}

func nativeProviderForSource(source string) (nativeProviderAdapter, bool) {
	nativeProviderAdapterOnce.Do(func() {
		nativeProviderAdapters = buildNativeProviderAdapters()
	})
	adapter, ok := nativeProviderAdapters[canonicalProviderSource(source)]
	return adapter, ok
}

func (adapter nativeProviderAdapter) catalogPage(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
	if adapter.catalog == nil {
		return nativeProviderCatalogPage{}, errors.New("站源不支援目錄")
	}
	result, err := adapter.catalog(ctx, engine, page, category)
	return result, newNativeProviderError(adapter.source, "目錄", err)
}

func (adapter nativeProviderAdapter) detailDrama(ctx context.Context, downloader *Downloader, sourceID string) (string, Drama, []Chapter, error) {
	if adapter.detail == nil {
		return "", Drama{}, nil, errors.New("站源不支援劇集詳情")
	}
	title, drama, chapters, err := adapter.detail(ctx, downloader, sourceID)
	return title, drama, chapters, newNativeProviderError(adapter.source, "詳情", err)
}
