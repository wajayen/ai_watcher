package core







import (



	"context"



	"errors"



	"html"



	"net/url"



	"regexp"



	"sort"



	"strconv"



	"strings"



	"time"



)







const (



	sourceAVBebe      = "avbebe"



	source18JAV       = "18jav"



	sourceTinyAVideo  = "tinyavideo"



	sourceAVJoy       = "avjoy"



	sourceMissav      = "missav"



	sourceJable       = "jable"



	avbebeBaseURL     = "https://avbebe.com"



	jav18BaseURL      = "https://18jav.tv"



	tinyAVideoBaseURL = "https://tinyavideo.com"



	avJoyBaseURL      = "https://avjoy.me"



	missavBaseURL     = "https://missav.ws"



	jableBaseURL      = "https://jable.tv"



)







type directVideoSite struct {



	id, name, base      string



	videoPath, mediaURL  *regexp.Regexp



	fallbackMediaURL *regexp.Regexp



	directMP4           bool



}







var (



	reDirectVideoLink  = regexp.MustCompile(`(?is)<a\b[^>]*>(.*?)</a>`)



	reDirectVideoImage = regexp.MustCompile(`(?is)<img\b[^>]*>`)



	avbebeSite         = directVideoSite{



		id: sourceAVBebe, name: "AVBebe", base: avbebeBaseURL,



		videoPath: regexp.MustCompile(`^/archives/(\d{1,12})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//(?:www\.)?52cute\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),



	}



	jav18Site = directVideoSite{



		id: source18JAV, name: "18JAV", base: jav18BaseURL,



		videoPath: regexp.MustCompile(`^/videos/([[:alnum:]_-]{1,180})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//(?:[a-z0-9-]+\.)*hshdkshd\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),



		fallbackMediaURL: regexp.MustCompile(`(?i)(?:https:)?//cdn\.18jav\.tv/storage/[A-Za-z0-9_-]{1,80}/preview\.mp4(?:\?[^"'\s<>\\]*)?`),



	}



	tinyAVideoSite = directVideoSite{



		id: sourceTinyAVideo, name: "TinyAVideo", base: tinyAVideoBaseURL,



		videoPath: regexp.MustCompile(`^/video/([[:alnum:]_-]{1,180})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//t\d+\.cdn2020\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),



	}



	avJoySite = directVideoSite{



		id: sourceAVJoy, name: "AVJoy", base: avJoyBaseURL,



		videoPath: regexp.MustCompile(`^/video/(\d{1,12}/[^/\\?#.]{1,180})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//media-cdn\d+\.avjoy\.me/[^"'\s<>\\]+?\.mp4(?:\?[^"'\s<>\\]*)?`),



		directMP4: true,



	}



	missavSite = directVideoSite{



		id: sourceMissav, name: "Missav", base: missavBaseURL,



		videoPath: regexp.MustCompile(`^/(?:([a-z0-9]{2,10}-\d{1,6})|dm\d+/[a-z0-9-]{1,180})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//(?:c\.|d\.)?surrit\.com/[^"'\s<>\\\\]+?\.m3u8(?:\\?[^"'\s<>\\\\]*)?`),



	}



	jableSite = directVideoSite{



		id: sourceJable, name: "Jable", base: jableBaseURL,



		videoPath: regexp.MustCompile(`^/videos/([[:alnum:]_-]{1,180})/?$`),



		mediaURL:  regexp.MustCompile(`(?i)(?:https:)?//(?:[a-z0-9.-]+\.)?mushroomtrack\.com/[^"'\s<>\\\\]+?\.m3u8(?:\\?[^"'\s<>\\\\]*)?`),



	}



)







func (site directVideoSite) adapter() nativeProviderAdapter {



	return nativeProviderAdapter{



		pagedSearch: site.id != sourceAVJoy,



		search: func(ctx context.Context, engine *nativeEngine, query string, page int) (nativeProviderSearchPage, error) {



			return site.searchPage(ctx, engine.downloader, query, page)



		},



		categories: func(context.Context, *nativeEngine, bool) ([]nativeCategory, error) {



			categories := []nativeCategory{{ID: "latest", Name: "最新影片"}}



			for _, category := range directVideoCategories[site.id] {



				categories = append(categories, nativeCategory{ID: category.id, Name: category.name})



			}



			return categories, nil



		},



		catalog: func(ctx context.Context, engine *nativeEngine, page int, category string) (nativeProviderCatalogPage, error) {



			return site.catalogPage(ctx, engine.downloader, page, category)



		},



		detail: func(ctx context.Context, d *Downloader, sourceID string) (string, Drama, []Chapter, error) {



			page, body, err := site.fetchPage(ctx, d, sourceID)



			if err != nil {



				return "", Drama{}, nil, err



			}



			title := firstNonEmpty(extractPageTitle(body), site.name)



			drama := Drama{



				ID: providerDramaID(site.id, sourceID), Source: site.id, SourceID: sourceID,



				Title: title, Name: title, ChannelName: site.name, Cover: directVideoDetailCover(body, page),



			}



			if len(site.mediaCandidates(body, page)) == 0 {



				return title, drama, nil, nil



			}



			return title, drama, []Chapter{{



				ID: providerChapterID(site.id, sourceID, "video"), Source: site.id,



				Title: title, PageURL: page, VideoURL: site.id + "-play://" + sourceID,



				CurrentEpisode: []byte("1"),



			}}, nil



		},



		playback: func(ctx context.Context, d *Downloader, task Task) (providerMedia, error) {



			_, sourceID, _ := splitProviderDramaID(task.DramaID)



			page, body, err := site.fetchPage(ctx, d, sourceID)



			if err != nil {



				return providerMedia{}, err



			}



			return site.resolveMedia(ctx, d, site.mediaCandidates(body, page))



		},



	}



}







func (site directVideoSite) parseCatalog(body string) []Drama {



	indices := make(map[string]int)



	covers := make(map[string]string)



	items := []Drama{}



	for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {



		opening, _, _ := strings.Cut(link[0], ">")



		address := resolveProviderURL(site.base, extractAttr(opening+">", "href"))



		parsed, err := url.Parse(address)



		if err != nil || parsed.Scheme != "https" || parsed.User != nil ||



			strings.TrimPrefix(parsed.Host, "www.") != strings.TrimPrefix(strings.TrimPrefix(site.base, "https://"), "www.") {



			continue



		}



		match := site.videoPath.FindStringSubmatch(parsed.Path)



		if len(match) == 0 {



			continue



		}



		id := match[1]



		cover := covers[id]



		if cover == "" {



			for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {



				for _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {



					cover = providerCoverAddress(extractAttr(image, attr), site.base)



					if cover != "" {



						break



					}



				}



				if cover != "" {



					covers[id] = cover



					break



				}



			}



		}



		if index, found := indices[id]; found {



			items[index].Cover = cover



			continue



		}



		title := firstNonEmpty(cleanText(link[1]), cleanText(extractAttr(link[1], "alt")), cleanText(extractAttr(opening+">", "title")))



		if title == "" {



			continue



		}



		indices[id] = len(items)



		items = append(items, Drama{



			ID: providerDramaID(site.id, id), Source: site.id, SourceID: id,



			Title: title, Name: title, ChannelName: site.name, TotalEpisode: 1, Cover: cover,



		})



	}



	return items



}







func directVideoDetailCover(body, page string) string {



	for _, tag := range coverMetaTag.FindAllString(body, -1) {



		switch strings.ToLower(extractAttr(tag, "property", "name")) {



		case "og:image", "og:image:secure_url", "twitter:image", "twitter:image:src":



			if address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {



				return address



			}



		}



	}



	return ""



}







func (site directVideoSite) fetchPage(ctx context.Context, d *Downloader, sourceID string) (string, string, error) {



	dir := "/video/"



	switch site.id {



	case sourceAVBebe:



		dir = "/archives/"



	case source18JAV:



		dir = "/videos/"



	case sourceJable:



		dir = "/videos/"



	case sourceMissav:



		dir = "/"



	}



	path := dir + sourceID + "/"



	match := site.videoPath.FindStringSubmatch(path)



	if len(match) == 0 || match[1] != sourceID {



		return "", "", errors.New("影片識別碼無效")



	}



	page := site.base + (&url.URL{Path: path}).EscapedPath()



	body, err := d.fetchProviderText(ctx, page, site.base+"/")



	return page, body, err



}







func (site directVideoSite) mediaCandidates(body, page string) []providerMedia {



	body = html.UnescapeString(strings.ReplaceAll(body, `\/`, "/"))



	if site.id == sourceMissav {



		if decoded := decodeJSPackerM3U8(body); decoded != "" {



			body = body + "\n" + decoded



		}



	}



	const limit = 8



	candidates := make([]providerMedia, 0, limit)



	seen := make(map[string]bool)



	for _, match := range site.mediaURL.FindAllString(body, -1) {



		address := resolveProviderURL(page, match)



		if !isProviderHTTPMediaURL(address) || seen[address] {



			continue



		}



		seen[address] = true



		candidates = append(candidates, providerMedia{URL: address, Referer: page})



		if len(candidates) == limit {



			break



		}



	}



			if site.fallbackMediaURL != nil {



				for _, match := range site.fallbackMediaURL.FindAllString(body, -1) {



					address := resolveProviderURL(page, match)



					if !isProviderHTTPMediaURL(address) || seen[address] {



						continue



					}



					seen[address] = true



					candidates = append(candidates, providerMedia{URL: address, Referer: page})



					if len(candidates) >= limit {



						break



					}



				}



			}



	return candidates



}







func (site directVideoSite) resolveMedia(ctx context.Context, d *Downloader, candidates []providerMedia) (providerMedia, error) {



	if len(candidates) == 0 {



		return providerMedia{}, errors.New("影片頁未提供可直接播放的媒體")



	}



	if site.directMP4 {



		first := candidates[0]



		first.Variants = candidates[1:]



		return first, nil



	}



	return d.resolvePlaylistCandidates(ctx, candidates)



}







func (d *Downloader) resolvePlaylistCandidates(ctx context.Context, candidates []providerMedia) (providerMedia, error) {



	ctx, cancel := context.WithTimeout(ctx, 12*time.Second)



	defer cancel()



	var lastErr error



	for index, candidate := range candidates {



		if err := ctx.Err(); err != nil {



			return providerMedia{}, err



		}



		address, _ := url.Parse(candidate.URL)



		if !strings.HasSuffix(strings.ToLower(address.Path), ".m3u8") {



			candidate.Variants = candidates[index+1:]



			return candidate, nil



		}



		probe, stop := context.WithTimeout(ctx, 3*time.Second)



		playlist, finalURL, err := d.fetchMediaPlaylist(probe, candidate.URL, candidate.Referer)



		stop()



		if err != nil {



			lastErr = err



			continue



		}



		duration := m3u8Duration(playlist)



		if duration <= 0 && !strings.Contains(playlist, "#EXT-X-STREAM-INF:") {



			lastErr = errors.New("播放清單未提供媒體片段")



			continue



		}



		candidate.URL, candidate.Playlist = finalURL, playlist



		if duration > 0 {



			candidate.Duration = duration



		}



		candidate.Variants = candidates[index+1:]



		return candidate, nil



	}



	return providerMedia{}, lastErr



}







var reJSPackerDict = regexp.MustCompile(`m3u8\|([A-Za-z0-9|]+)`)



var reJSPackerHex = regexp.MustCompile(`(?i)\b([0-9a-f])\b`)



var reDecodedURL = regexp.MustCompile(`(?i)https?://[^"'<>\\ ]+`)







func decodeJSPackerM3U8(body string) string {



	match := reJSPackerDict.FindStringSubmatch(body)



	if len(match) != 2 {



		return ""



	}



	tokens := append([]string{"m3u8"}, strings.Split(match[1], "|")...)



	if len(tokens) == 0 || tokens[0] != "m3u8" {



		return ""



	}



	dict := make(map[string]string, len(tokens))



	for index, token := range tokens {



		if index < len(tokens) {



			dict[hexToken(index)] = token



		}



	}



	decoded := reJSPackerHex.ReplaceAllStringFunc(body, func(m string) string { return dict[m] })



	decoded = html.UnescapeString(strings.ReplaceAll(decoded, `\/`, "/"))



	decoded = strings.ReplaceAll(decoded, "://.surrit.com/", "://c.surrit.com/")



	var urls []string



	for _, candidate := range reDecodedURL.FindAllString(decoded, -1) {



		if strings.Contains(candidate, ".m3u8") {



			urls = append(urls, candidate)



		}



	}



	if len(urls) == 0 {



		return ""



	}



	sort.SliceStable(urls, func(i, j int) bool {



		return strings.Contains(urls[i], "1080p") && !strings.Contains(urls[j], "1080p")



	});



	return strings.Join(urls, "\n")



}







func hexToken(index int) string {



	if index < 0 || index > 15 {



		return ""



	}



	return strconv.FormatInt(int64(index), 16)



}



