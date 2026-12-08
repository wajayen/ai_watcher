package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
)

const sourceGimyAnime = "gimy-anime"
const gimyAnimeBaseURL = "https://gimy.tw"

var reGimyAnimeID = regexp.MustCompile(`^\d{1,12}$`)
var reGimyAnimeDetail = regexp.MustCompile(`^/voddetail/(\d{1,12})\.html$`)
var reGimyAnimePlay = regexp.MustCompile(`^/vodplay/(\d{1,12})-(\d{1,6})-(\d{1,6})\.html$`)
var reGimyAnimeList = regexp.MustCompile(`(?is)<ul\b[^>]*id=["']con_playlist_\d+["'][^>]*>(.*?)</ul>`)
var reGimyAnimeHeading = regexp.MustCompile(`(?is)<h1\b[^>]*>(.*?)</h1>`)
var reGimyAnimeBackground = regexp.MustCompile(`(?i)background(?:-image)?\s*:\s*url\(["']?([^"')]+)`)
var gimyAnimeCategories = []nativeCategory{
	{ID: "4", Name: "全部動漫"}, {ID: "29", Name: "港台動漫"},
	{ID: "30", Name: "日韓動漫"}, {ID: "31", Name: "大陸動漫"},
	{ID: "32", Name: "歐美動漫"}, {ID: "33", Name: "海外動漫"},
}

type gimyAnimeEpisode struct {
	path, title, route string
	number             int
}

func validGimyAnimeCategory(category string) bool {
	for _, item := range gimyAnimeCategories {
		if item.ID == category {
			return true
		}
	}
	return false
}

func newGimyAnimeAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		pagedSearch: true,
		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {
			return engine.downloader.searchGimyAnime(ctx, query, page)
		},
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return append([]nativeCategory{}, gimyAnimeCategories...), nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if category == "" {
				category = "4"
			}
			if !validGimyAnimeCategory(category) || page < 1 || page > 10000 {
				return nativeProviderCatalogPage{}, errors.New("動漫分類或頁碼無效")
			}
			address := gimyAnimeBaseURL + "/vodshow/" + category + "--------" + strconv.Itoa(page) + "---.html"

			body, err := engine.downloader.fetchProviderText(ctx, address, gimyAnimeBaseURL+"/")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := parseGimyAnimeCatalog(body)
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("Gimy 動漫未提供可辨識的目錄")
			}
			more := false
			next := "/vodshow/" + category + "--------" + strconv.Itoa(page+1) + "---.html"
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				target, err := url.Parse(resolveProviderURL(gimyAnimeBaseURL, extractAttr(opening+">", "href")))
				if err == nil && target.Host == "gimy.tw" && (target.Path == next || target.Path == "/vodtype/"+category+"-"+strconv.Itoa(page+1)+".html") {
					more = true
				}
			}
			return nativeProviderCatalogPage{Items: items, HasMore: more}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			body, routes, err := d.gimyAnimeDetail(ctx, id)
			if err != nil {
				return "", Drama{}, nil, err
			}
			title := extractPageTitle(body)
			if match := reGimyAnimeHeading.FindStringSubmatch(body); len(match) > 1 {
				title = cleanText(match[1])
			}
			address := gimyAnimeBaseURL + "/voddetail/" + id + ".html"
			primary := gimyAnimePrimary(routes)
			if len(primary) == 0 {
				return "", Drama{}, nil, errors.New("Gimy 動漫暫無可播放分集")
			}
			drama := Drama{ID: providerDramaID(sourceGimyAnime, id), Source: sourceGimyAnime, SourceID: id, Title: title, Name: title,
				ChannelName: "Gimy 動漫", CategoryName: "動漫", Cover: directVideoDetailCover(body, address), EpisodeCount: len(primary), TotalEpisode: len(primary)}
			chapters := make([]Chapter, 0, len(primary))
			for _, episode := range primary {
				chapters = append(chapters, Chapter{ID: providerChapterID(sourceGimyAnime, id, strconv.Itoa(episode.number)), Source: sourceGimyAnime,
					Title: episode.title, PageURL: gimyAnimeBaseURL + episode.path, Referer: address, CurrentEpisode: json.RawMessage(strconv.Itoa(episode.number))})
			}
			return title, drama, chapters, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			_, id, _ := splitProviderDramaID(task.DramaID)
			_, routes, err := d.gimyAnimeDetail(ctx, id)
			if err != nil {
				return providerMedia{}, err
			}
			number := chapterEpisodeNumber(task.Chapter, task.Index)
			if number < 1 || task.Chapter.ID != providerChapterID(sourceGimyAnime, id, strconv.Itoa(number)) {
				return providerMedia{}, errors.New("動漫分集識別碼無效")
			}
			primary := gimyAnimePrimary(routes)
			var selected *gimyAnimeEpisode
			for index := range primary {
				if primary[index].number == number {
					selected = &primary[index]
					break
				}
			}
			if selected == nil {
				return providerMedia{}, errors.New("動漫分集已變更，請重新整理詳情")
			}
			collect, stop := context.WithTimeout(ctx, 12*time.Second)
			defer stop()
			candidates := []providerMedia{}
			seen := map[string]bool{}
			attempts := 0
			for _, route := range routes {
				for _, episode := range route {
					if episode.number != number || (episode.route != selected.route && cleanText(episode.title) != cleanText(selected.title)) {
						continue
					}
					page := gimyAnimeBaseURL + episode.path
					attempts++
					probe, cancel := context.WithTimeout(collect, 3*time.Second)
					body, err := d.fetchProviderText(probe, page, gimyAnimeBaseURL+"/voddetail/"+id+".html")
					cancel()
					if err != nil {
						continue
					}
					media := parseGimyaiPlayerURL(body, page)
					parsed, err := url.Parse(media)
					if err == nil && isProviderHTTPMediaURL(media) && (strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") || strings.HasSuffix(strings.ToLower(parsed.Path), ".mp4")) && !seen[media] {
						seen[media] = true
						candidates = append(candidates, providerMedia{URL: media, Referer: page})
					}
				}
				if attempts >= 4 || collect.Err() != nil {
					break
				}
			}
			if len(candidates) == 0 {
				return providerMedia{}, errors.New("Gimy 動漫未提供可直接播放的媒體，請稍後重試")
			}
			return d.resolvePlaylistCandidates(ctx, candidates)
		},
	}
}

func parseGimyAnimeCatalog(body string) []Drama {
	items := []Drama{}
	seen := map[string]bool{}
	for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		if !directVideoClass(extractAttr(opening+">", "class"), "video-pic") {
			continue
		}
		target, err := url.Parse(resolveProviderURL(gimyAnimeBaseURL, extractAttr(opening+">", "href")))
		if err != nil || target.Host != "gimy.tw" {
			continue
		}
		match := reGimyAnimeDetail.FindStringSubmatch(target.Path)
		if len(match) < 2 || seen[match[1]] {
			continue
		}
		title := cleanText(extractAttr(opening+">", "title"))
		if title == "" {
			continue
		}
		cover := providerCoverAddress(extractAttr(opening+">", "data-original", "data-src"), gimyAnimeBaseURL)
		if cover == "" {
			if background := reGimyAnimeBackground.FindStringSubmatch(extractAttr(opening+">", "style")); len(background) > 1 {
				cover = providerCoverAddress(background[1], gimyAnimeBaseURL)
			}
		}
		if cover == "" {
			for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {
				cover = providerCoverAddress(extractAttr(image, "data-original", "data-src", "src"), gimyAnimeBaseURL)
				if cover != "" {
					break
				}
			}
		}
		seen[match[1]] = true
		items = append(items, Drama{ID: providerDramaID(sourceGimyAnime, match[1]), Source: sourceGimyAnime, SourceID: match[1], Title: title, Name: title, Cover: cover, ChannelName: "Gimy 動漫", CategoryName: "動漫"})
	}
	return items
}

func (d *Downloader) gimyAnimeDetail(ctx context.Context, id string) (string, [][]gimyAnimeEpisode, error) {
	if !reGimyAnimeID.MatchString(id) {
		return "", nil, errors.New("動漫識別碼無效")
	}
	body, err := d.fetchProviderText(ctx, gimyAnimeBaseURL+"/voddetail/"+id+".html", gimyAnimeBaseURL+"/vodtype/4.html")
	if err != nil {
		return "", nil, err
	}
	routes := [][]gimyAnimeEpisode{}
	seen := map[string]bool{}
	for _, block := range reGimyAnimeList.FindAllStringSubmatch(body, -1) {
		episodes := []gimyAnimeEpisode{}
		for _, link := range reDirectVideoLink.FindAllStringSubmatch(block[1], -1) {
			opening, _, _ := strings.Cut(link[0], ">")
			target, err := url.Parse(resolveProviderURL(gimyAnimeBaseURL, extractAttr(opening+">", "href")))
			if err != nil || target.Host != "gimy.tw" || seen[target.Path] {
				continue
			}
			match := reGimyAnimePlay.FindStringSubmatch(target.Path)
			if len(match) < 4 || match[1] != id {
				continue
			}
			number, _ := strconv.Atoi(match[3])
			if number < 1 {
				continue
			}
			seen[target.Path] = true
			episodes = append(episodes, gimyAnimeEpisode{path: target.Path, title: cleanText(link[1]), route: match[2], number: number})
		}
		if len(episodes) > 0 {
			sort.SliceStable(episodes, func(i, j int) bool { return episodes[i].number < episodes[j].number })
			routes = append(routes, episodes)
		}
	}
	return body, routes, nil
}

func gimyAnimePrimary(routes [][]gimyAnimeEpisode) []gimyAnimeEpisode {
	var primary []gimyAnimeEpisode
	for _, route := range routes {
		if len(route) > len(primary) {
			primary = route
		}
	}
	return primary
}
