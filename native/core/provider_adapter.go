package core

import (
	"context"
	"errors"
	"sync"
)

type nativeProviderCatalogPage struct {
	AIPageMode string
	Items      []Drama
	HasMore    bool
	Hongguo    *hongguoCatalogState
}

type nativeProviderSearchPage struct {
	Page    int
	Items   []Drama
	HasMore bool
	Warning string
	Limited bool
}

type nativeProviderAdapter struct {
	source            string
	singlePageCatalog bool
	disableDownloads  bool
	disableCasting    bool
	pagedSearch       bool
	searchSuggestions bool
	categories        func(context.Context, *nativeEngine, bool) ([]nativeCategory, error)
	catalog           func(context.Context, *nativeEngine, int, string) (nativeProviderCatalogPage, error)
	search            func(context.Context, *nativeEngine, string, int) (nativeProviderSearchPage, error)
	detail            func(context.Context, *Downloader, string) (string, Drama, []Chapter, error)
	playback          func(context.Context, *Downloader, Task) (providerMedia, error)
}

var nativeProviderAdapterOnce sync.Once
var nativeProviderAdapters map[string]nativeProviderAdapter

type nativeSourceSearch struct {
	Online      bool `json:"online"`
	Paged       bool `json:"paged"`
	Suggestions bool `json:"suggestions"`
}

type nativeSourceCapabilities struct {
	Search       nativeSourceSearch `json:"search"`
	Categories   bool               `json:"categories"`
	CatalogPaged bool               `json:"catalogPaged"`
	Downloads    bool               `json:"downloads"`
	Casting      bool               `json:"casting"`
}

func (adapter nativeProviderAdapter) capabilities() nativeSourceCapabilities {
	return nativeSourceCapabilities{
		Search:       nativeSourceSearch{Online: adapter.search != nil, Paged: adapter.search != nil && adapter.pagedSearch, Suggestions: adapter.search != nil && adapter.searchSuggestions},
		Categories:   adapter.categories != nil,
		CatalogPaged: adapter.catalog != nil && !adapter.singlePageCatalog,
		Downloads:    adapter.playback != nil && !adapter.disableDownloads,
		Casting:      adapter.playback != nil && !adapter.disableCasting,
	}
}

func nativeSourceCapabilitiesMap() map[string]nativeSourceCapabilities {
	nativeProviderAdapterOnce.Do(func() { nativeProviderAdapters = buildNativeProviderAdapters() })
	result := make(map[string]nativeSourceCapabilities, len(nativeProviderAdapters))
	for id, adapter := range nativeProviderAdapters {
		if nativeSourceAvailable(id) {
			result[id] = adapter.capabilities()
		}
	}
	return result
}

func nativeSourceSearchCapabilities() map[string]nativeSourceSearch {
	result := map[string]nativeSourceSearch{}
	for source, capabilities := range nativeSourceCapabilitiesMap() {
		result[source] = capabilities.Search
	}
	return result
}

func nativeSourceCategoryCapabilities() map[string]bool {
	result := map[string]bool{}
	for source, capabilities := range nativeSourceCapabilitiesMap() {
		result[source] = capabilities.Categories
	}
	return result
}

func buildNativeProviderAdapters() map[string]nativeProviderAdapter {
	adapters := map[string]nativeProviderAdapter{
		sourceHongguo:       newHongguoProviderAdapter(),
		sourceHuangdou:      newHuangdouProviderAdapter(),
		sourceHuangguoAI:    newHuangguoAIProviderAdapter(),
		sourceHuangguoVideo: newHuangguoVideoProviderAdapter(),
		sourceHuangju:       newHuangjuProviderAdapter(),
		sourceCloudFront:    newCloudFrontProviderAdapter(),
		sourceGimyai:        newGimyaiProviderAdapter(),
		sourceMvffm:         newMvffmProviderAdapter(),
		sourceDramasQ:       newSeriesQAdapter(sourceDramasQ),
		sourceDramaq:        newDramaqAdapter(),
		sourceChinaQ:        newSeriesQAdapter(sourceChinaQ),
		sourceAVBebe:        avbebeSite.adapter(),
		source18JAV:         jav18Site.adapter(),
		sourceTinyAVideo:    tinyAVideoSite.adapter(),
		sourceAVJoy:         avJoySite.adapter(),
		sourceMissav:        missavSite.adapter(),
		sourceJable:         jableSite.adapter(),
		source85xvideo:      Site85xvideo.adapter(),
		sourceHohoj:         SiteHohoj.adapter(),
		sourceJavninja:      SiteJavninja.adapter(),
		sourceNjavtv:        SiteNjavtv.adapter(),
		sourceSupjav:        SiteSupjav.adapter(),
		sourceJavfilms:      SiteJavfilms.adapter(),
		sourceGoodav17:      SiteGoodav17.adapter(),
		sourceHayav:         SiteHayav.adapter(),
		sourceGetav:         SiteGetav.adapter(),
		sourceGgjave:        SiteGgjave.adapter(),
		sourceBestjavporn:   SiteBestjavporn.adapter(),
		sourceJavdock:       SiteJavdock.adapter(),
		sourceNjav:          SiteNjav.adapter(),
		sourceThanju:        SiteThanju.adapter(),
		source3kor:          Site3kor.adapter(),
		sourceAv01:          SiteAv01.adapter(),
		sourceTktube:        SiteTktube.adapter(),
		sourceIkanbot:       SiteIkanbot.adapter(),

		sourceXiaoyakankan: newXiaoyakankanAdapter(),
		sourceGimyAnime:    newGimyAnimeAdapter(),
		sourceJanime:       newJanimeAdapter(),
	}
	for source, adapter := range adapters {
		adapter.source = source
		adapters[source] = adapter
	}
	return adapters
}

func (adapter nativeProviderAdapter) categoryOptions(ctx context.Context, engine *nativeEngine, source string, force bool) ([]nativeCategory, error) {
	if adapter.categories == nil {
		return []nativeCategory{{Name: "全部"}}, nil
	}
	categories, err := engine.liveCategories(ctx, adapter.source, force)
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
