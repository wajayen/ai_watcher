package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

const sourceReelShort = "reelshort"
const reelshortBaseURL = "https://www.reelshort.com"

var (
	reReelShortEpisode = regexp.MustCompile(`/episodes/(?:episode-(\d+)|trailer)-([a-z0-9][a-z0-9-]{1,120})-([a-z0-9]{8,12})(?:\?[^"'<>\s]*)?$`)
	reReelShortSlug    = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{1,120}$`)
	reReelShortChapter = regexp.MustCompile(`^[a-z0-9]{8,12}$`)
	reReelShortBuildID = regexp.MustCompile(`"buildId"\s*:\s*"([^"]+)"`)
	reReelShortM3U8    = regexp.MustCompile(`https?://[^"'\s\\]+\.m3u8[^"'\s\\]*`)
	reReelShortAnchor  = regexp.MustCompile(`(?is)<a\b[^>]*href=["'](/episodes/[^"']+)["'][^>]*>(.*?)</a>`)
	reReelShortAlt     = regexp.MustCompile(`(?is)<img\b[^>]*alt=["']([^"']+)["']`)
	reReelShortCover   = regexp.MustCompile(`(?is)<img\b[^>]*src=["']([^"']+)["']`)
)

func newReelShortAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		singlePageCatalog: true,
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if page > 1 {
				return nativeProviderCatalogPage{Items: []Drama{}}, nil
			}
			address := reelshortBaseURL + "/"
			body, err := engine.downloader.fetchProviderText(ctx, address, address)
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseReelShortCatalog(body, address)
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("ReelShort 目錄未回傳可辨識資料")
			}
			return nativeProviderCatalogPage{Items: items}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			slug, chapterID, ok := splitReelShortDramaID(id)
			if !ok {
				return "", Drama{}, nil, errors.New("ReelShort 劇集識別碼無效")
			}
			pageURL := fmt.Sprintf("%s/episodes/episode-1-%s-%s", reelshortBaseURL, slug, chapterID)
			body, err := d.fetchProviderText(ctx, pageURL, reelshortBaseURL+"/")
			if err != nil {
				return "", Drama{}, nil, err
			}
			buildID := firstMatchText(reReelShortBuildID, body)
			if buildID == "" {
				return "", Drama{}, nil, errors.New("ReelShort 頁面缺少 buildId，無法解析劇集資料")
			}
			dataURL := fmt.Sprintf("%s/_next/data/%s/en/movie/%s.json", reelshortBaseURL, buildID, slug)
			raw, err := d.fetchProviderText(ctx, dataURL, pageURL)
			if err != nil {
				return "", Drama{}, nil, err
			}
			var payload struct {
				PageProps struct {
					Data struct {
						BookTitle string `json:"book_title"`
						BookPic   string `json:"book_pic"`
						OnlineBase []struct {
							SerialNumber int    `json:"serial_number"`
							ChapterID    string `json:"chapter_id"`
							ChapterType  int    `json:"chapter_type"`
						} `json:"online_base"`
					} `json:"data"`
				} `json:"pageProps"`
			}
			if json.Unmarshal([]byte(raw), &payload) != nil {
				return "", Drama{}, nil, errors.New("ReelShort 劇集資料格式無效")
			}
			if len(payload.PageProps.Data.OnlineBase) == 0 {
				return "", Drama{}, nil, errors.New("ReelShort 劇集暫無可播放分集")
			}
			title := strings.TrimSpace(payload.PageProps.Data.BookTitle)
			drama := Drama{
				ID:           providerDramaID(sourceReelShort, id),
				Source:       sourceReelShort,
				SourceID:     slug + "~" + chapterID,
				Title:        firstNonEmpty(title, slug),
				Name:         firstNonEmpty(title, slug),
				Cover:        strings.TrimSpace(payload.PageProps.Data.BookPic),
				CategoryName: "劇集",
			}
			seen := map[string]bool{}
			var chapters []Chapter
			for _, entry := range payload.PageProps.Data.OnlineBase {
				if entry.SerialNumber <= 0 || entry.ChapterID == "" || !reReelShortChapter.MatchString(entry.ChapterID) {
					continue
				}
				key := strconv.Itoa(entry.SerialNumber)
				if seen[key] {
					continue
				}
				seen[key] = true
				chapters = append(chapters, Chapter{
					ID:             providerChapterID(sourceReelShort, slug, key),
					Source:         sourceReelShort,
					Title:          fmt.Sprintf("第 %s 集", key),
					PageURL:        fmt.Sprintf("%s/episodes/episode-%s-%s-%s", reelshortBaseURL, key, slug, entry.ChapterID),
					Referer:        pageURL,
					CurrentEpisode: rawEpisode(entry.SerialNumber),
				})
			}
			if len(chapters) == 0 {
				return "", drama, nil, errors.New("ReelShort 劇集暫無可播放分集")
			}
			drama.EpisodeCount = len(chapters)
			return drama.DisplayTitle(), drama, chapters, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			pageURL := strings.TrimSpace(task.Chapter.PageURL)
			if pageURL == "" {
				return providerMedia{}, errors.New("ReelShort 分集播放頁無效")
			}
			body, err := d.fetchProviderText(ctx, pageURL, reelshortBaseURL+"/")
			if err != nil {
				return providerMedia{}, err
			}
			match := reReelShortM3U8.FindString(body)
			if match == "" || !isProviderHTTPMediaURL(match) {
				return providerMedia{}, errors.New("ReelShort 站源未提供可用播放地址")
			}
			return providerMedia{URL: match, Referer: pageURL}, nil
		},
	}
}

func splitReelShortDramaID(id string) (string, string, bool) {
	parts := strings.SplitN(strings.TrimSpace(id), "~", 2)
	if len(parts) != 2 {
		return "", "", false
	}
	slug, chapterID := strings.TrimSpace(parts[0]), strings.TrimSpace(parts[1])
	if !reReelShortSlug.MatchString(slug) || !reReelShortChapter.MatchString(chapterID) {
		return "", "", false
	}
	return slug, chapterID, true
}

func parseReelShortCatalog(body, address string) []Drama {
	var items []Drama
	indices := map[string]bool{}
	for _, link := range reReelShortAnchor.FindAllStringSubmatch(body, -1) {
		href := resolveProviderURL(address, link[1])
		parsed, err := url.Parse(href)
		if err != nil || parsed.Hostname() != "www.reelshort.com" {
			continue
		}
		match := reReelShortEpisode.FindStringSubmatch(parsed.Path)
		if len(match) < 4 {
			continue
		}
		slug, chapterID := match[2], match[3]
		if indices[slug] {
			continue
		}
		title := ""
		if m := reReelShortAlt.FindStringSubmatch(link[2]); len(m) > 1 {
			title = cleanText(m[1])
		}
		if title == "" {
			title = cleanText(link[2])
		}
		if title == "" {
			title = slug
		}
		cover := ""
		if m := reReelShortCover.FindStringSubmatch(link[2]); len(m) > 1 {
			cover = resolveProviderURL(address, m[1])
		}
		indices[slug] = true
		items = append(items, Drama{
			ID:           providerDramaID(sourceReelShort, slug+"~"+chapterID),
			Source:       sourceReelShort,
			SourceID:     slug + "~" + chapterID,
			Title:        title,
			Name:         title,
			Cover:        cover,
			CategoryName: "劇集",
		})
	}
	return items
}
