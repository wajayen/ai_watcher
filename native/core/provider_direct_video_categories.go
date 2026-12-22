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
	paged := route != "/" && (site.id == sourceTinyAVideo || site.id == sourceAVJoy)
	if page > 1 && !paged {
		return nativeProviderCatalogPage{Items: []Drama{}}, nil
	}
	address := site.base + (&url.URL{Path: route}).EscapedPath()
	if page > 1 {
		address += "?page=" + strconv.Itoa(page-pageOffset)
	}
	body, err := d.fetchProviderText(ctx, address, site.base+"/")
	if err != nil {
		return nativeProviderCatalogPage{}, err
	}
	items := site.parseCatalog(body)
	if len(items) == 0 {
		return nativeProviderCatalogPage{}, errors.New("未回傳可辨識的影片目錄")
	}
	return nativeProviderCatalogPage{
		Items: items, HasMore: paged && directVideoHasPage(body, address, route, page+1-pageOffset),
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
