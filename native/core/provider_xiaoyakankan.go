package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/url"
	"regexp"
	"strconv"
	"strings"
)

const sourceXiaoyakankan = "xiaoyakankan"
const xiaoyakankanBaseURL = "https://tw.xiaoyakankan.com"

var reXiaoyaID = regexp.MustCompile(`^[a-f0-9]{10}$`)
var reXiaoyaPlayer = regexp.MustCompile(`\bvar\s+pp\s*=\s*`)
var reXiaoyaHeading = regexp.MustCompile(`(?is)<h1\b[^>]*>(.*?)</h1>`)
var xiaoyaCatalogSite = directVideoSite{
	id: sourceXiaoyakankan, name: "小鴨看看", base: xiaoyakankanBaseURL,
	videoPath: regexp.MustCompile(`^/post/([a-f0-9]{10})\.html$`),
}
var xiaoyaCategories = []nativeCategory{
	{ID: "15", Name: "全部福利"},
	{ID: "1551", Name: "韓國"}, {ID: "1552", Name: "日本"},
	{ID: "1555", Name: "大陸"}, {ID: "1553", Name: "香港"},
	{ID: "1554", Name: "台灣"}, {ID: "1556", Name: "美國"},
	{ID: "1557", Name: "歐洲"}, {ID: "1558", Name: "印度"},
	{ID: "1559", Name: "東南亞"}, {ID: "1550", Name: "其它"},
}

func validXiaoyaCategory(category string) bool {
	for _, item := range xiaoyaCategories {
		if item.ID == category {
			return true
		}
	}
	return false
}

func newXiaoyakankanAdapter() nativeProviderAdapter {
	return nativeProviderAdapter{
		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {
			return append([]nativeCategory{}, xiaoyaCategories...), nil
		},
		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {
			if category == "" {
				category = "15"
			}
			if !validXiaoyaCategory(category) || page < 1 || page > 10000 {
				return nativeProviderCatalogPage{}, errors.New("小鴨看看分類或頁碼無效")
			}
			route := xiaoyaCategoryRoute(category, page)
			body, err := engine.downloader.fetchProviderText(ctx, xiaoyakankanBaseURL+route, xiaoyakankanBaseURL+"/cat/15.html")
			if err != nil {
				return nativeProviderCatalogPage{}, err
			}
			items := xiaoyaCatalogSite.parseCatalog(body)
			titles := map[string]string{}
			more := false
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				target, err := url.Parse(resolveProviderURL(xiaoyakankanBaseURL, extractAttr(opening+">", "href")))
				if err != nil || target.Host != "tw.xiaoyakankan.com" {
					continue
				}
				if target.Path == xiaoyaCategoryRoute(category, page+1) {
					more = true
				}
				if match := xiaoyaCatalogSite.videoPath.FindStringSubmatch(target.Path); len(match) > 1 && directVideoClass(extractAttr(opening+">", "class"), "title") {
					titles[match[1]] = cleanText(link[1])
				}
			}
			for index := range items {
				if title := titles[items[index].SourceID]; title != "" {
					items[index].Title, items[index].Name = title, title
				}
			}
			if len(items) == 0 {
				return nativeProviderCatalogPage{}, errors.New("小鴨看看未回傳可辨識的影片目錄")
			}
			return nativeProviderCatalogPage{Items: items, HasMore: more}, nil
		},
		detail: func(ctx context.Context, d *Downloader, id string) (string, Drama, []Chapter, error) {
			address, body, lines, err := d.xiaoyaDetail(ctx, id)
			if err != nil {
				return "", Drama{}, nil, err
			}
			title := extractPageTitle(body)
			if heading := reXiaoyaHeading.FindStringSubmatch(body); len(heading) > 1 {
				title = cleanText(heading[1])
			}
			title = firstNonEmpty(title, "小鴨看看影片")
			count := xiaoyaEpisodeCount(lines)
			if count == 0 {
				return "", Drama{}, nil, errors.New("小鴨看看暫無可直接播放的線路")
			}
			drama := Drama{ID: providerDramaID(sourceXiaoyakankan, id), Source: sourceXiaoyakankan, SourceID: id,
				Title: title, Name: title, ChannelName: "小鴨看看", Cover: directVideoDetailCover(body, address), TotalEpisode: count, EpisodeCount: count}
			chapters := make([]Chapter, 0, count)
			for number := 1; number <= count; number++ {
				label := "第 " + strconv.Itoa(number) + " 集"
				if count == 1 {
					label = "播放正片"
				}
				chapters = append(chapters, Chapter{ID: providerChapterID(sourceXiaoyakankan, id, strconv.Itoa(number)),
					Source: sourceXiaoyakankan, Title: label, PageURL: address, Referer: address,
					VideoURL: "xiaoyakankan-play://" + id + "/" + strconv.Itoa(number), CurrentEpisode: json.RawMessage(strconv.Itoa(number))})
			}
			return title, drama, chapters, nil
		},
		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {
			_, id, _ := splitProviderDramaID(task.DramaID)
			address, _, lines, err := d.xiaoyaDetail(ctx, id)
			if err != nil {
				return providerMedia{}, err
			}
			count := xiaoyaEpisodeCount(lines)
			number := chapterEpisodeNumber(task.Chapter, task.Index)
			if number < 1 || number > count || task.Chapter.ID != providerChapterID(sourceXiaoyakankan, id, strconv.Itoa(number)) {
				return providerMedia{}, errors.New("小鴨看看分集識別碼無效")
			}
			candidates := []providerMedia{}
			seen := map[string]bool{}
			for _, line := range lines {
				if len(line) != count {
					continue
				}
				media := line[number-1]
				if !seen[media] {
					candidates = append(candidates, providerMedia{URL: media, Referer: address})
					seen[media] = true
				}
			}
			return d.resolvePlaylistCandidates(ctx, candidates)
		},
	}
}

func xiaoyaCategoryRoute(category string, page int) string {
	if page == 1 {
		return "/cat/" + category + ".html"
	}
	return "/cat/" + category + "-" + strconv.Itoa(page) + ".html"
}

func xiaoyaEpisodeCount(lines [][]string) int {
	count := 0
	for _, line := range lines {
		count = max(count, len(line))
	}
	return count
}

func (d *Downloader) xiaoyaDetail(ctx context.Context, id string) (string, string, [][]string, error) {
	if !reXiaoyaID.MatchString(id) {
		return "", "", nil, errors.New("小鴨看看影片識別碼無效")
	}
	address := xiaoyakankanBaseURL + "/post/" + id + ".html"
	body, err := d.fetchProviderText(ctx, address, xiaoyakankanBaseURL+"/cat/15.html")
	if err != nil {
		return "", "", nil, err
	}
	marker := reXiaoyaPlayer.FindStringIndex(body)
	if marker == nil {
		return "", "", nil, errors.New("小鴨看看未提供播放器資料")
	}
	var player struct {
		No    string              `json:"no"`
		Lines [][]json.RawMessage `json:"lines"`
	}
	if json.NewDecoder(strings.NewReader(body[marker[1]:])).Decode(&player) != nil || player.No != id || len(player.Lines) > 128 {
		return "", "", nil, errors.New("小鴨看看播放器資料無效")
	}
	lines := [][]string{}
	for _, raw := range player.Lines {
		if len(raw) != 4 {
			continue
		}
		var count int
		var media []string
		if json.Unmarshal(raw[2], &count) != nil || json.Unmarshal(raw[3], &media) != nil || count < 1 || count > 1000 || count != len(media) {
			continue
		}
		valid := true
		for _, value := range media {
			parsed, err := url.Parse(value)
			if err != nil || !isProviderHTTPMediaURL(value) || (!strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") && !strings.HasSuffix(strings.ToLower(parsed.Path), ".mp4")) {
				valid = false
				break
			}
		}
		if valid {
			lines = append(lines, media)
		}
	}
	return address, body, lines, nil
}
