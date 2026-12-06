package core

import (
	"context"
	"errors"
	"html"
	"net/url"
	"regexp"
	"strings"
)

const (
	sourceAVBebe  = "avbebe"
	avbebeBaseURL = "https://avbebe.com"
)

var (
	reAVBebeLink     = regexp.MustCompile(`(?is)<a\b[^>]*>(.*?)</a>`)
	reAVBebePath     = regexp.MustCompile(`^/archives/(\d{1,12})/?$`)
	reAVBebeID       = regexp.MustCompile(`^\d{1,12}$`)
	reAVBebeManifest = regexp.MustCompile(`(?i)(?:https:)?//(?:www\.)?52cute\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`)
)

func newAVBebeProviderAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return []nativeCategory{{ID: "latest", Name: "最新影片"}}, nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if page > 1 {
				return nativeProviderCatalogPage{Items: []Drama{}}, nil
			}
			body, err := engine.downloader.fetchProviderText(ctx, avbebeBaseURL+"/", avbebeBaseURL+"/")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseAVBebeCatalog(body)
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("AVBebe 未回傳可辨識的影片目錄")
			}
			return nativeProviderCatalogPage{Items: items}, nil
		},
		detail: func(ctx context.Context, d *Downloader, sourceID string) (string, Drama, []Chapter, error) {
			page, body, err := d.fetchAVBebePage(ctx, sourceID)
			if err != nil {
				return "", Drama{}, nil, err
			}
			title := firstNonEmpty(extractPageTitle(body), "AVBebe")
			drama := Drama{
				ID: providerDramaID(sourceAVBebe, sourceID), Source: sourceAVBebe, SourceID: sourceID,
				Title: title, Name: title, ChannelName: "AVBebe",
			}
			if avbebeManifest(body, page) == "" {
				return title, drama, nil, nil
			}
			return title, drama, []Chapter{{
				ID: providerChapterID(sourceAVBebe, sourceID, "video"), Source: sourceAVBebe,
				Title: title, PageURL: page, VideoURL: "avbebe-play://" + sourceID,
				CurrentEpisode: []byte("1"),
			}}, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			_, sourceID, _ := splitProviderDramaID(task.DramaID)
			page, body, err := d.fetchAVBebePage(ctx, sourceID)
			if err != nil {
				return providerMedia{}, err
			}
			address := avbebeManifest(body, page)
			if address == "" {
				return providerMedia{}, errors.New("AVBebe 影片頁未提供可直接播放的 HLS 清單")
			}
			playlist, finalURL, err := d.fetchMediaPlaylist(ctx, address, page)
			if err != nil {
				return providerMedia{}, err
			}
			duration := m3u8Duration(playlist)
			if duration <= 0 && !strings.Contains(playlist, "#EXT-X-STREAM-INF:") {
				return providerMedia{}, errors.New("AVBebe 播放清單未提供媒體片段")
			}
			return providerMedia{URL: finalURL, Referer: page, Playlist: playlist, Duration: duration}, nil
		},
	}
}

func parseAVBebeCatalog(body string) []Drama {
	seen := make(map[string]bool)
	items := []Drama{}
	for _, link := range reAVBebeLink.FindAllStringSubmatch(body, -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		address := resolveProviderURL(avbebeBaseURL, extractAttr(opening+">", "href"))
		parsed, err := url.Parse(address)
		if err != nil || parsed.Scheme != "https" || parsed.User != nil ||
			(parsed.Host != "avbebe.com" && parsed.Host != "www.avbebe.com") {
			continue
		}
		match := reAVBebePath.FindStringSubmatch(parsed.Path)
		if len(match) == 0 || seen[match[1]] {
			continue
		}
		title := firstNonEmpty(cleanText(link[1]), cleanText(extractAttr(link[1], "alt")), cleanText(extractAttr(opening+">", "title")))
		if title == "" {
			continue
		}
		id := match[1]
		seen[id] = true
		items = append(items, Drama{
			ID: providerDramaID(sourceAVBebe, id), Source: sourceAVBebe, SourceID: id,
			Title: title, Name: title, ChannelName: "AVBebe", TotalEpisode: 1,
		})
	}
	return items
}

func (d *Downloader) fetchAVBebePage(ctx context.Context, sourceID string) (string, string, error) {
	if !reAVBebeID.MatchString(sourceID) {
		return "", "", errors.New("AVBebe 影片識別碼無效")
	}
	page := avbebeBaseURL + "/archives/" + sourceID
	body, err := d.fetchProviderText(ctx, page, avbebeBaseURL+"/")
	return page, body, err
}

func avbebeManifest(body, page string) string {
	body = html.UnescapeString(strings.ReplaceAll(body, `\/`, "/"))
	return resolveProviderURL(page, reAVBebeManifest.FindString(body))
}
