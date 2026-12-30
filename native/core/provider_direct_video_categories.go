package core

import (
	"context"
	"errors"
	"net/url"
	"strconv"
	"strings"
)

type directVideoCategory struct {
	id, name, path string
}

var directVideoCategories = map[string][]directVideoCategory{
	sourceAVBebe: {
		{"chinese", "華語探花", "/華語av-探花"},
		{"animation-3d", "3D 動畫", "/3d動畫"},
		{"ai-short", "AI 短劇", "/華語成人ai短劇"},
		{"ai-video", "AI 影片", "/華語成人ai影片"},
	},
	source18JAV: {
		{"japanese", "日本", "/categories/jav"},
		{"taiwan", "台灣", "/categories/taiwan-av"},
		{"chinese-subtitle", "中文字幕", "/categories/chinese-subtitle"},
		{"uncensored", "無碼", "/categories/uncensored"},
		{"uniform", "Uniform", "/categories/uniform"},
		{"roleplay", "Roleplay", "/categories/roleplay"},
		{"pantyhose", "Pantyhose", "/categories/pantyhose"},
		{"lesbian", "GL Yuri", "/categories/lesbian"},
		{"bdsm", "SM", "/categories/bdsm"},
	},
	sourceTinyAVideo: {
		{"japanese", "日本", "/japanese/new"},
		{"asian", "亞洲", "/asian/new"},
		{"korean", "韓國", "/korean/new"},
		{"western", "歐美", "/western/new"},
		{"fc2", "FC2", "/fc2/new"},
		{"ai-video", "AI 影片", "/ai/new"},
		{"animation", "動畫", "/hentai/new"},
		{"uncensored", "無碼", "/uncensored-leak/new"},
	},
	sourceAVJoy: {
		{"japanese", "日本", "/videos/japan"},
		{"chinese", "華語", "/videos/china"},
		{"asian", "亞洲", "/videos/asian"},
		{"uncensored", "無碼", "/videos/uncensored"},
		{"jav", "JAV", "/videos/jav"},
	},
	sourceHanime1: {
		{"lianfan", "裏番", "/search?genre=裏番"},
		{"paomian", "泡麵番", "/search?genre=泡麵番"},
		{"motion", "Motion Anime", "/search?genre=Motion%20Anime"},
		{"3dcg", "3DCG", "/search?genre=3DCG"},
		{"25d", "2.5D", "/search?genre=2.5D"},
		{"2d", "2D動畫", "/search?genre=2D動畫"},
		{"ai-gen", "AI生成", "/search?genre=AI生成"},
		{"mmd", "MMD", "/search?genre=MMD"},
		{"cosplay", "Cosplay", "/search?genre=Cosplay"},
	},
}

func directVideoCategoryPath(source, id string) (string, bool) {
	if id == "" || id == "latest" {
		return "/", true
	}
	for _, category := range directVideoCategories[source] {
		if category.id == id {
			return category.path, true
		}
	}
	return "", false
}

func (site directVideoSite) catalogPage(ctx context.Context, d *Downloader, page int, category string) (nativeProviderCatalogPage, error) {
	route, ok := directVideoCategoryPath(site.id, category)
	if !ok {
		return nativeProviderCatalogPage{}, errors.New("影片分類無效")
	}
	pageOffset := 0
	if site.id == sourceTinyAVideo {
		pageOffset = 1
	}
	paged := site.id == sourceMissav || (route != "/" && (site.id == sourceTinyAVideo || site.id == sourceAVJoy || site.id == sourceHanime1))
	if page > 1 && !paged {
		return nativeProviderCatalogPage{Items: []Drama{}}, nil
	}
	routeURL, err := url.Parse(route)
	if err != nil {
		return nativeProviderCatalogPage{}, errors.New("影片分類路由無效")
	}
	address := site.base + routeURL.EscapedPath()
	if routeURL.RawQuery != "" {
		address += "?" + routeURL.RawQuery
	}
	if page > 1 {
		if strings.Contains(route, "?") {
			address += "&page=" + strconv.Itoa(page-pageOffset)
		} else {
			address += "?page=" + strconv.Itoa(page-pageOffset)
		}
	}
	body, cached := d.cachedPage(address)
	if !cached {
		fetched, err := site.fetchWithMirrors(ctx, d, address)
		if err != nil {
			return nativeProviderCatalogPage{}, err
		}
		body = fetched
		d.storePage(address, body)
	}
	items := site.parseCatalog(body)
	if len(items) == 0 {
		return nativeProviderCatalogPage{}, errors.New("未回傳可辨識的影片目錄")
	}
	return nativeProviderCatalogPage{
		Items: items, HasMore: paged && directVideoHasPage(body, address, routeURL.Path, page+1-pageOffset),
	}, nil
}

func directVideoHasPage(body, address, route string, page int) bool {
	base, _ := url.Parse(address)
	for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		candidate, err := url.Parse(extractAttr(opening+">", "href"))
		if err != nil {
			continue
		}
		candidate = base.ResolveReference(candidate)
		if providerMediaOrigin(candidate) == providerMediaOrigin(base) && candidate.Path == route &&
			candidate.Query().Get("page") == strconv.Itoa(page) {
			return true
		}
	}
	return false
}
