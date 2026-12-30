package core

import (
	"crypto/aes"

	"crypto/cipher"

	"crypto/md5"

	"crypto/rc4"

	"crypto/sha256"

	"context"

	"encoding/base64"
	"encoding/hex"

	"encoding/json"

	"errors"

	"fmt"

	"html"

	"io"

	"net/http"

	"net/url"
	"os"
	"path/filepath"


	"regexp"

	"sort"

	"strconv"

	"strings"

	"time"
)

const (
	sourceAVBebe = "avbebe"

	source18JAV = "18jav"

	sourceTinyAVideo = "tinyavideo"

	sourceAVJoy = "avjoy"

	sourceMissav = "missav"

	sourceJable = "jable"

	sourceHanime1 = "hanime1"
	baseHanime1   = "https://hanime1.me"


	sourceHohoj = "hohoj"

	sourceJavninja = "javninja"

	sourceNjavtv = "njavtv"

	sourceSupjav = "supjav"

	sourceJavfilms = "javfilms"

	sourceGoodav17 = "goodav17"

	sourceHayav = "hayav"

	sourceGetav = "getav"

	sourceGgjave = "ggjav"

	sourceBestjavporn = "bestjavporn"

	sourceJavdock = "javdock"

	sourceNjav = "njav"

	sourceThanju = "thanju"


	sourceAv01 = "av01"

	sourceTktube = "tktube"

	sourceYfsp = "yfsp"

	sourceIkanbot = "ikanbot"

	avbebeBaseURL = "https://avbebe.com"

	jav18BaseURL = "https://18jav.tv"

	tinyAVideoBaseURL = "https://tinyavideo.com"

	avJoyBaseURL = "https://avjoy.me"

	missavBaseURL = "https://missav.ws"

	jableBaseURL = "https://jable.tv"


	baseHohoj = "https://hohoj.tv"

	baseJavninja = "https://jav.ninja"

	baseNjavtv = "https://njavtv.com"

	baseSupjav = "https://supjav.com"

	baseJavfilms = "https://javfilms.com"

	baseGoodav17 = "https://goodav17.com"

	baseHayav = "https://hayav.com"

	baseGetav = "https://getav.net"

	baseGgjave = "https://ggjav.com"

	baseBestjavporn = "https://www.bestjavporn.com"

	baseJavdock = "https://www.javdock.com"

	baseNjav = "https://www.njav.com"

	baseThanju = "https://www.thanju.com"


	baseAv01 = "https://www.av01.media"

	baseTktube = "https://tktube.com"

	baseYfsp = "https://www.yfsp.tv"

	baseIkanbot = "https://www1.ikanbot.com"
)

type directVideoSite struct {
	id, name, base string

	videoPath, mediaURL *regexp.Regexp

	fallbackMediaURL *regexp.Regexp

	directMP4 bool

	pageURL func(base, id string) string
	// mirrors 是同一站源的備援網域；主站被 CDN 擋或回空內容時依序改走鏡像。
	mirrors []string

	detailPath func(id string) string

	fallbackPage func(id string) string

	catalogID string

	detailHasMedia func(body string) bool

	playback func(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error)
}

var (
	reDirectVideoLink = regexp.MustCompile(`(?is)<a\b[^>]*>(.*?)</a>`)

	reDirectVideoImage = regexp.MustCompile(`(?is)<img\b[^>]*>`)

	avbebeSite = directVideoSite{

		id: sourceAVBebe, name: "AVBebe", base: avbebeBaseURL,

		videoPath: regexp.MustCompile(`^/archives/(\d{1,12})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//(?:www\.)?52cute\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),
	}

	jav18Site = directVideoSite{

		id: source18JAV, name: "18JAV", base: jav18BaseURL,

		videoPath: regexp.MustCompile(`^/videos/([[:alnum:]_-]{1,180})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//(?:[a-z0-9-]+\.)*(?:hshdkshd|cdnlab)\.(?:com|live)/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),

		fallbackMediaURL: regexp.MustCompile(`(?i)(?:https:)?//cdn\.18jav\.tv/storage/[A-Za-z0-9_-]{1,80}/preview\.mp4(?:\?[^"'\s<>\\]*)?`),
	}

	tinyAVideoSite = directVideoSite{

		id: sourceTinyAVideo, name: "TinyAVideo", base: tinyAVideoBaseURL,

		videoPath: regexp.MustCompile(`^/video/([[:alnum:]_-]{1,180})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//t\d+\.cdn2020\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`),
	}

	avJoySite = directVideoSite{

		id: sourceAVJoy, name: "AVJoy", base: avJoyBaseURL,

		videoPath: regexp.MustCompile(`^/video/(\d{1,12}/[^/\\?#.]{1,180})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//media-cdn\d+\.avjoy\.me/[^"'\s<>\\]+?\.mp4(?:\?[^"'\s<>\\]*)?`),

		directMP4: true,
	}

	missavSite = directVideoSite{

		id: sourceMissav, name: "Missav", base: missavBaseURL,
		mirrors: []string{"https://missav88.cc", "https://missav.com", "https://missav123.cc"},

		videoPath: regexp.MustCompile(`^/(?:([a-z0-9]{2,10}-\d{1,6})|dm\d+/[a-z0-9-]{1,180})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//(?:c\.|d\.)?surrit\.com/[^"'\s<>\\\\]+?\.m3u8(?:\\?[^"'\s<>\\\\]*)?`),
	}

	jableSite = directVideoSite{

		id: sourceJable, name: "Jable", base: jableBaseURL,

		videoPath: regexp.MustCompile(`^/videos/([[:alnum:]_-]{1,180})/?$`),

		mediaURL: regexp.MustCompile(`(?i)(?:https:)?//(?:[a-z0-9.-]+\.)?mushroomtrack\.com/[^"'\s<>\\\\]+?\.m3u8(?:\\?[^"'\s<>\\\\]*)?`),
	}
)

var (
	SiteHanime1 = directVideoSite{
		id: sourceHanime1, name: "Hanime1", base: baseHanime1,
		catalogID:  "v",
		detailPath: func(id string) string { return "/download?v=" + id },
		fallbackPage: func(id string) string { return "/watch?v=" + id },
		mediaURL:   regexp.MustCompile(`(?i)https://vdownload\.hembed\.com/\d+-\d+p\.mp4\?secure=[^"\s<>\\]+`),
		directMP4:  true,
	}

	SiteHayav = directVideoSite{
		id: sourceHayav, name: "HayAV", base: baseHayav,
		videoPath:  regexp.MustCompile(`^/video/chinese-subtitles/([[:alnum:]_-]{1,120})c/?$`),
		detailPath: func(id string) string { return "/video/chinese-subtitles/" + id + "c/" },
		playback:   hayavPlayback,
	}
)

const pageCacheTTL = 15 * time.Minute

func pageCachePath(d *Downloader, address string) string {
	sum := sha256.Sum256([]byte(address))
	return filepath.Join(d.cfg.dataDir, "pagecache", hex.EncodeToString(sum[:])+".html")
}

// cachedPage 回傳 15 分鐘內同址目錄頁快取，命中即免過 Edge 盾。
func (d *Downloader) cachedPage(address string) (string, bool) {
	if d.cfg.dataDir == "" {
		return "", false
	}
	info, err := os.Stat(pageCachePath(d, address))
	if err != nil || info.Size() == 0 {
		return "", false
	}
	if time.Since(info.ModTime()) > pageCacheTTL {
		return "", false
	}
	body, err := os.ReadFile(pageCachePath(d, address))
	if err != nil || strings.TrimSpace(string(body)) == "" {
		return "", false
	}
	return string(body), true
}

func (d *Downloader) storePage(address, body string) {
	if d.cfg.dataDir == "" || strings.TrimSpace(body) == "" {
		return
	}
	_ = writeNativeCacheFile(pageCachePath(d, address), []byte(body))
}

// fetchWithMirrors 依序常試主站與鏡像網域，回傳第一個成功且非空的頁面內容。
func (site directVideoSite) fetchWithMirrors(ctx context.Context, d *Downloader, address string) (string, error) {
	var lastErr error
	var lastBody string
	maxAttempts := 1
	if site.detailPath != nil && site.mediaURL != nil {
		maxAttempts = 3
	}
	for attempt := 1; attempt <= maxAttempts; attempt++ {
		if attempt > 1 {
			select {
			case <-time.After(time.Duration(attempt) * time.Second):
			case <-ctx.Done():
				return "", ctx.Err()
			}
		}
		target := address
		if !strings.Contains(address, "?") {
			target += "/"
		}
		for _, candidate := range append([]string{site.base}, site.mirrors...) {
			mirrorTarget := target
			if candidate != site.base && !strings.Contains(address, "?") {
				mirrorTarget = candidate + "/"
			}
			body, err := d.fetchProviderText(ctx, address, mirrorTarget)
			if err == nil && strings.TrimSpace(body) != "" {
				if site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0 {
					return body, nil
				}
				lastBody = body
				lastErr = fmt.Errorf("%s 頁面未取得播放位址", site.name)
				continue
			}
			if err != nil {
				lastErr = err
			}
		}
	}
	if lastBody != "" {
		return lastBody, nil
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("%s 主站與鏡像網域都回傳空內容", site.name)
}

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

			hasMedia := len(site.mediaCandidates(body, page)) > 0

			if site.detailHasMedia != nil {

				hasMedia = hasMedia || site.detailHasMedia(body)

			}

			if !hasMedia {

				return title, drama, []Chapter{{

					ID: providerChapterID(site.id, sourceID, "video"), Source: site.id,

					Title: title, PageURL: page, VideoURL: site.id + "-play://" + sourceID,

					CurrentEpisode: []byte("1"),

				}}, nil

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

			if site.playback != nil {

				return site.playback(ctx, d, site, page, body)

			}

			if media, err := site.resolveMedia(ctx, d, site.mediaCandidates(body, page)); err == nil {

				return media, nil

			}

			if renderMedia, renderErr := d.adultEdgeRenderPlayback(ctx, site, page, body); renderErr == nil {

				return renderMedia, nil

			}

			return providerMedia{}, errors.New("成人站源靜態與 Edge 渲染均未取得播放位址")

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

		var id string

		if site.catalogID != "" {

			id = parsed.Query().Get(site.catalogID)

		} else {

			match := site.videoPath.FindStringSubmatch(parsed.Path)

			if len(match) == 0 {

				continue

			}

			id = match[1]

		}

		if id == "" || !validProviderCatalogID(id) {

			continue

		}

		cover := covers[id]

		if cover == "" {

			for _, image := range reDirectVideoImage.FindAllString(link[1], -1) {

				if strings.Contains(strings.ToLower(image), "placeholder") {

					continue

				}

				for _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {

					if address := providerCoverAddress(extractAttr(image, attr), site.base); address != "" {

						cover = address

						break

					}

				}

			}

			if cover != "" {

				covers[id] = cover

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

	for _, image := range reDirectVideoImage.FindAllString(body, -1) {

		class := strings.ToLower(extractAttr(image, "class"))

		if !strings.Contains(class, "poster-preload") && !strings.Contains(class, "fifu-featured") {

			continue

		}

		for _, attr := range []string{"data-src", "data-original", "src"} {

			if address := providerCoverAddress(extractAttr(image, attr), page); address != "" {

				return address

			}

		}

	}

	return ""

}

func (site directVideoSite) fetchPage(ctx context.Context, d *Downloader, sourceID string) (string, string, error) {

	if site.detailPath != nil {
		page := site.base + site.detailPath(sourceID)
		body, err := site.fetchWithMirrors(ctx, d, page)
		if err == nil && (site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0) {
			return page, body, nil
		}
		if site.fallbackPage != nil {
			fallback := site.base + site.fallbackPage(sourceID)
			fallbackBody, fallbackErr := d.fetchProviderText(ctx, fallback, site.base+"/")
			if fallbackErr == nil && len(siteMediaURLMatches(site, fallbackBody)) > 0 {
				return fallback, fallbackBody, nil
			}
		}
		return page, body, err
	}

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

	if len(match) == 0 || (match[1] != sourceID && strings.Trim(path, "/") != sourceID) {

		return "", "", errors.New("影片識別碼無效")

	}

	page := site.base + (&url.URL{Path: path}).EscapedPath()

	body, err := site.fetchWithMirrors(ctx, d, page)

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

	for _, match := range siteMediaURLMatches(site, body) {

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

		if strings.HasSuffix(strings.ToLower(candidate.URL), ".m3u8") && candidate.Playlist != "" {
			candidate.Duration = m3u8Duration(candidate.Playlist)
			return candidate, nil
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

	})

	return strings.Join(urls, "\n")

}

var reNjavIframeURL = regexp.MustCompile(`(?i)<iframe[^>]+src="([^"]+)"`)

var reMissavSurritUUID = regexp.MustCompile(`(?i)https?://c\.surrit\.com/([a-z0-9-]{8,64})/(?:playlist|\d+p)?[^"\s]*\.m3u8`)
var reJableHLSURL   = regexp.MustCompile(`(?i)var\s+hlsUrl\s*=\s*["']([^"']+\.m3u8)["']`)
var re3korPayload = regexp.MustCompile(`(?i)data-payload="([A-Za-z0-9+/=]{48,})"`)
var reGGJavMirrorURL = regexp.MustCompile(`(?i)https?://video-[a-z0-9.-]+\.ggjav\.com/[^"'<>\s\\]+?\.m3u8(?:\?[^"'<>\s\\]*)?`)

var reGenericMediaURL = regexp.MustCompile(`(?i)https?://[^"'<>\s\\]+?\.(?:m3u8|mp4)(?:\?[^"'<>\s\\]*)?`)
var reImageMediaSuffix = regexp.MustCompile(`(?i)\.(?:jpg|jpeg|png|webp|gif|svg)$`)
var reEmbedUParam = regexp.MustCompile(`(?i)[?&]u=([A-Za-z0-9+/=_%-]+)`)
var reGGJavBlobVar = regexp.MustCompile(`var\s+l\s*=\s*'([A-Za-z0-9+/=]+)'`)
var reSurritM3U8 = regexp.MustCompile(`(?i)(?:https:)?//(?:c\.|d\.)?surrit\.com/[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`)
var reSupjavVideoBG = regexp.MustCompile(`id="dz_video"[^>]*bg="([^"]+)"`)
var reSupjavServerLink = regexp.MustCompile(`class="btn-server"[^>]*data-link="([^"]+)"`)
var reSupjavPageToken = regexp.MustCompile(`\?c=([A-Za-z0-9+/=_%.-]+)`)
var reHayavSecret = regexp.MustCompile(`data-secret="([A-Za-z0-9+/=]+)"`)
var reGetavStorageBase = regexp.MustCompile(`storage_base\s*[:=]\s*['"]([^'"]+)['"]`)
var reGeojTokenV2 = regexp.MustCompile(`token_v2\s*[:=]\s*['"]([^'"]+)['"]`)
var reGeojExpires = regexp.MustCompile(`expires\s*[:=]\s*['"]?(\d+)['"]?`)
var reAv01Access = regexp.MustCompile(`access_token\s*[:=]\s*['"]([^'"]+)['"]`)
var reNjavVideoID = regexp.MustCompile(`Video\(\{id:\s*['"]?(\d+)`)
var reNjavDataID = regexp.MustCompile(`data-id="(\d+)"`)
var reNjavPlayerM3U8 = regexp.MustCompile(`(?i)(?:https:)?//[^"'\s<>\\]+?\.m3u8(?:\?[^"'\s<>\\]*)?`)
var reNjavPlayerFile = regexp.MustCompile(`(?i)(?:https:)?//[^"'\s<>\\]+?\.mp4(?:\?[^"'\s<>\\]*)?`)
var reThanjuPlayLink = regexp.MustCompile(`(?i)href="(/play/\d+/\d+-1\.html[^"]*)"`)
var reThanjuEncrypt = regexp.MustCompile(`encrypt=(\d)`)
var re3korPlayID = regexp.MustCompile(`bb_a\('([A-Za-z0-9_-]+)'`)
var reBestjavConfig = regexp.MustCompile(`data-config="([A-Za-z0-9+/=]+)"`)
var reTktubeFile = regexp.MustCompile(`(?i)/get_file/[A-Za-z0-9_-]+/([A-Za-z0-9_-]+)_(\d{3,4})p\.mp4`)
var reIkanbotCurrentID = regexp.MustCompile(`current_id\s*[:=]\s*['"]?(\d+)`)
var reIkanbotMtype = regexp.MustCompile(`mtype\s*[:=]\s*['"]?(\w+)['"]?`)
var reIkanbotToken = regexp.MustCompile(`e_token\s*[:=]\s*['"]([^'"]+)['"]`)

func scanGenericMedia(page, body string, excludes ...string) []providerMedia {
	decoded := html.UnescapeString(strings.ReplaceAll(body, `\/`, "/"))
	const limit = 8
	candidates := make([]providerMedia, 0, limit)
	seen := map[string]bool{}
	for _, match := range reGenericMediaURL.FindAllString(decoded, -1) {
		address := resolveProviderURL(page, match)
		parsed, err := url.Parse(address)
		if err != nil || !isProviderHTTPMediaURL(address) || seen[address] {
			continue
		}
		if reImageMediaSuffix.MatchString(parsed.Path) {
			continue
		}
		lower := strings.ToLower(parsed.Host + parsed.Path)
		skip := false
		for _, exclude := range excludes {
			if exclude != "" && strings.Contains(lower, exclude) {
				skip = true
				break
			}
		}
		if skip {
			continue
		}
		seen[address] = true
		candidates = append(candidates, providerMedia{URL: address, Referer: page})
		if len(candidates) == limit {
			break
		}
	}
	return candidates
}

func genericPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string, excludes ...string) (providerMedia, error) {
	return site.resolveMedia(ctx, d, scanGenericMedia(page, body, excludes...))
}

func decodeBytesShift(raw []byte, delta byte) []byte {
	out := make([]byte, len(raw))
	for index := range raw {
		out[index] = raw[index] - delta
	}
	return out
}

func decodeBase64String(value string) ([]byte, bool) {
	decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(value))
	return decoded, err == nil && len(decoded) > 0
}

func decodeEmbedB64(value string) string {
	decoded, ok := decodeBase64String(value)
	if !ok {
		return ""
	}
	return string(decoded)
}

func withEmbedDecoded(candidates []providerMedia) []providerMedia {
	if len(candidates) == 0 {
		return candidates
	}
	seen := map[string]bool{}
	result := make([]providerMedia, 0, len(candidates))
	for _, candidate := range candidates {
		address := candidate.URL
		if parsed, err := url.Parse(address); err == nil {
			if encoded := parsed.Query().Get("u"); encoded != "" {
				if decoded, ok := decodeBase64String(encoded); ok {
					address = string(decoded)
					parsed.RawQuery = ""
				}
			}
		}
		if address == "" || seen[address] {
			continue
		}
		seen[address] = true
		candidate.URL = address
		result = append(result, candidate)
	}
	return result
}

func scanJSONMediaURLs(body string) []string {
	if !json.Valid([]byte(body)) {
		return nil
	}
	var payload any
	if err := json.Unmarshal([]byte(body), &payload); err != nil {
		return nil
	}
	seen := map[string]bool{}
	urls := []string{}
	var visit func(value any)
	visit = func(value any) {
		switch item := value.(type) {
		case map[string]any:
			for key, child := range item {
				lower := strings.ToLower(key)
				if strings.Contains(lower, "url") || lower == "src" || lower == "playurl" {
					if text, ok := child.(string); ok && strings.HasPrefix(text, "http") && !seen[text] {
						seen[text] = true
						urls = append(urls, text)
					}
				}
				visit(child)
			}
		case []any:
			for _, child := range item {
				visit(child)
			}
		}
	}
	visit(payload)
	return urls
}

func candidatesFromURLs(page string, urls []string) []providerMedia {
	const limit = 8
	candidates := make([]providerMedia, 0, limit)
	seen := map[string]bool{}
	for _, raw := range urls {
		address := resolveProviderURL(page, raw)
		if !isProviderHTTPMediaURL(address) || seen[address] {
			continue
		}
		seen[address] = true
		candidates = append(candidates, providerMedia{URL: address, Referer: page})
		if len(candidates) == limit {
			break
		}
	}
	return candidates
}

func hohojPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	if match := reEmbedUParam.FindStringSubmatch(body); len(match) == 2 {
		if decoded, ok := decodeBase64String(match[1]); ok {
			if urls := scanJSONMediaURLs(string(decoded)); len(urls) > 0 {
				return site.resolveMedia(ctx, d, withEmbedDecoded(candidatesFromURLs(page, urls)))
			}
			if inner := decodeEmbedB64(string(decoded)); inner != "" {
				if urls := scanJSONMediaURLs(inner); len(urls) > 0 {
					return site.resolveMedia(ctx, d, withEmbedDecoded(candidatesFromURLs(page, urls)))
				}
			}
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func ggjavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	if match := reGGJavBlobVar.FindStringSubmatch(body); len(match) == 2 {
		if decoded, ok := decodeBase64String(decodeEmbedB64(match[1])); ok {
			if json.Valid(decoded) {
				if urls := scanJSONMediaURLs(string(decoded)); len(urls) > 0 {
					return site.resolveMedia(ctx, d, withEmbedDecoded(candidatesFromURLs(page, urls)))
				}
			}
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func goodav17Playback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	if match := reEmbedUParam.FindStringSubmatch(body); len(match) == 2 {
		if decoded := decodeEmbedB64(match[1]); decoded != "" {
			if urls := scanJSONMediaURLs(decoded); len(urls) > 0 {
				return site.resolveMedia(ctx, d, withEmbedDecoded(candidatesFromURLs(page, urls)))
			}
		}
	}
	mirror := reGGJavMirrorURL.FindStringSubmatch(body)
	if len(mirror) == 2 {
		if address := resolveProviderURL(page, mirror[1]); isProviderHTTPMediaURL(address) {
			return site.resolveMedia(ctx, d, []providerMedia{{URL: address, Referer: page}})
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func supjavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	bg := reSupjavVideoBG.FindStringSubmatch(body)
	server := reSupjavServerLink.FindStringSubmatch(body)
	if len(bg) != 2 || len(server) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	bridge := resolveProviderURL(page, server[1]+"?l="+bg[1])
	bridgeBody, err := d.fetchProviderText(ctx, bridge, page)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	token := reSupjavPageToken.FindStringSubmatch(bridgeBody)
	if len(token) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	decoded, ok := decodeBase64String(token[1])
	if !ok {
		return genericPlayback(ctx, d, site, page, body)
	}
	reversed := append([]byte(nil), decoded...)
	for left, right := 0, len(reversed)-1; left < right; left, right = left+1, right-1 {
		reversed[left], reversed[right] = reversed[right], reversed[left]
	}
	final := resolveProviderURL(bridge, "?c="+string(reversed))
	return site.resolveMedia(ctx, d, []providerMedia{{URL: final, Referer: bridge}})
}

var reHayavPlayerToken = regexp.MustCompile(`data-hayav-player-token="([A-Za-z0-9+/=_.-]{8,})"`)
var reHayavPackerEval = regexp.MustCompile(`return p}\('((?:\\.|[^'])*)',(\d+),\d+,'([A-Za-z0-9|._-]+)'\.split\('\|'\)\)`)
var reStreamtapeGetVideo = regexp.MustCompile(`(?i)/get_video\?id=([^&"]+)&expires=(\d+)&ip=([^&"]+)&token=([^&"]+)`)
var reVinovoMetaToken = regexp.MustCompile(`(?i)<meta\s+name="token"\s+content="([0-9a-f]{12,64})"`)
var reVinovoFileCode = regexp.MustCompile(`(?i)<meta\s+name="file_code"\s+content="([A-Za-z0-9_-]{4,64})"`)
var reVinovoDataBase = regexp.MustCompile(`(?i)data-base="(https?://[^"]+)"`)
var reMixdropCSRF = regexp.MustCompile(`(?i)<meta\s+name="csrf"\s+content="([0-9a-f]{12,64})"`)
var reMixdropRef = regexp.MustCompile(`MDCore\.ref\s*=\s*"([^"]+)"`)
var reVidorevListingPost = regexp.MustCompile(`data-post-id="(\d+)"`)
var reVidorevQueryP = regexp.MustCompile(`"p"\s*:\s*"(\d+)"`)

func packerToken(index int, radix int64) string {
	if radix < 2 || radix > 36 {
		return ""
	}
	return strconv.FormatInt(int64(index), int(radix))
}


func decodeDecimalByteStream(body string) string {
	var out strings.Builder
	for _, token := range strings.Fields(body) {
		value, err := strconv.Atoi(token)
		if err != nil || value < 0 || value > 255 {
			return body
		}
		out.WriteByte(byte(value))
	}
	return out.String()
}

func unpackJSPacker(body string) string {
	match := reHayavPackerEval.FindStringSubmatch(body)
	if len(match) != 4 {
		return ""
	}
	radix, err := strconv.ParseInt(match[2], 10, 64)
	if err != nil {
		return ""
	}
	keys := strings.Split(match[3], "|")
	out := match[1]
	for index := len(keys) - 1; index >= 0; index-- {
		token := packerToken(index, radix)
		if token == "" || keys[index] == "" {
			continue
		}
		out = regexp.MustCompile(`\b`+regexp.QuoteMeta(token)+`\b`).ReplaceAllString(out, keys[index])
	}
	out = strings.ReplaceAll(out, `\'`, "'")
	out = html.UnescapeString(strings.ReplaceAll(out, `\/`, "/"))
	return out
}

func (d *Downloader) adultEdgeRenderPlayback(ctx context.Context, site directVideoSite, page, body string) (providerMedia, error) {
	u := newEdgeUnlocker(d.cfg.dataDir)
	if !u.available() {
		return providerMedia{}, errors.New("Edge 渲染取流僅限 Windows")
	}
	if err := u.ensureBrowser(ctx); err != nil {
		return providerMedia{}, err
	}
	defer u.shutdown()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		return providerMedia{}, err
	}
	defer conn.close()
	if err := conn.call(ctx, "Page.enable", nil); err != nil {
		return providerMedia{}, err
	}
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": page}); err != nil {
		return providerMedia{}, err
	}
	time.Sleep(12 * time.Second)
	rendered, err := conn.evaluate(ctx, `(()=>{try{return document.documentElement.outerHTML;}catch(e){return "";}})()`)
	if err != nil || strings.TrimSpace(rendered) == "" {
		return providerMedia{}, errors.New("Edge 渲染頁無內容")
	}
	candidates := site.mediaCandidates(rendered, page)
	if site.id == sourceMissav {
		for _, match := range reMissavSurritUUID.FindAllStringSubmatch(rendered, -1) {
			if len(match) != 2 || match[1] == "" {
				continue
			}
			base := "https://c.surrit.com/" + match[1]
			candidates = append(candidates,
				providerMedia{URL: base + "/playlist.m3u8", Referer: page},
				providerMedia{URL: base + "/1080p/video.m3u8", Referer: page},
				providerMedia{URL: base + "/720p/video.m3u8", Referer: page})
		}
	}
	if site.id == sourceJable {
		if match := reJableHLSURL.FindStringSubmatch(rendered); len(match) == 2 && strings.HasPrefix(match[1], "http") {
			candidates = append([]providerMedia{{URL: match[1], Referer: page}}, candidates...)
		}
	}
	if len(candidates) == 0 {
		return providerMedia{}, errors.New("Edge 渲染頁無播放位址")
	}
	return d.resolvePlaylistCandidates(ctx, candidates)
}

func hayavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	if media, err := d.hayavVidorevAjaxPlayback(ctx, site, page, body); err == nil {
		return media, nil
	}
	seenTokens := map[string]bool{}
	for _, match := range reHayavPlayerToken.FindAllStringSubmatch(body, -1) {
		if len(match) != 2 || seenTokens[match[1]] {
			continue
		}
		seenTokens[match[1]] = true
		embedURL, err := d.hayavPilotEmbedURL(ctx, site, page, match[1])
		if err != nil || embedURL == "" {
			continue
		}
		if media, err := d.hayavEmbedPlayback(ctx, site, page, embedURL); err == nil {
			return media, nil
		}
	}
	secret := reHayavSecret.FindStringSubmatch(body)
	if len(secret) == 2 {
		key := []byte("MySuperSecretKey2026")
		if decoded, ok := decodeBase64String(secret[1]); ok {
			xored := make([]byte, len(decoded))
			for index := range decoded {
				xored[index] = decoded[index] ^ key[index%len(key)]
			}
			if urls := scanJSONMediaURLs(string(xored)); len(urls) > 0 {
				return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
			}
			return hayavMirrorFallback(ctx, d, site, page, string(xored))
		}
	}
	return hayavMirrorFallback(ctx, d, site, page, body)
}

func (d *Downloader) hayavPilotEmbedURL(ctx context.Context, site directVideoSite, page, token string) (string, error) {
	form := url.Values{}
	form.Set("action", "hayav_player_pilot_source")
	form.Set("token", token)
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, site.base+"/wp-admin/admin-ajax.php", strings.NewReader(form.Encode()))
	if err != nil {
		return "", err
	}
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", page)
	request.Header.Set("X-Requested-With", "XMLHttpRequest")
	var body []byte
	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		response, reqErr := d.doCatalogRequestWithTimeout(request, 15*time.Second)
		if reqErr != nil {
			lastErr = reqErr
			continue
		}
		readBody, readErr := io.ReadAll(io.LimitReader(response.Body, 512<<10))
		response.Body.Close()
		if readErr != nil {
			lastErr = readErr
			continue
		}
		if response.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("hayav pilot source HTTP %d", response.StatusCode)
			continue
		}
		body = readBody
		lastErr = nil
		break
	}
	if lastErr != nil {
		return "", lastErr
	}
	var payload struct {
		Success bool `json:"success"`
		Data    struct {
			HTML string `json:"html"`
		} `json:"data"`
	}
	if err := json.Unmarshal(body, &payload); err != nil || payload.Data.HTML == "" {
		return "", errors.New("hayav pilot source 無嵌入播放器")
	}
	match := reNjavIframeURL.FindStringSubmatch(payload.Data.HTML)
	if len(match) != 2 {
		return "", errors.New("hayav pilot source 無 iframe 播放位址")
	}
	return resolveProviderURL(page, match[1]), nil
}

func (d *Downloader) hayavVidorevAjaxPlayback(ctx context.Context, site directVideoSite, page, body string) (providerMedia, error) {
	postID := reVidorevListingPost.FindStringSubmatch(body)
	if len(postID) != 2 {
		return providerMedia{}, errors.New("vidorev listing 無 data-post-id")
	}
	form := url.Values{}
	form.Set("action", "get_player_params")
	form.Set("post_id", postID[1])
	if p := reVidorevQueryP.FindStringSubmatch(body); len(p) == 2 && p[1] != "" {
		form.Set("p", p[1])
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, site.base+"/wp-admin/admin-ajax.php", strings.NewReader(form.Encode()))
	if err != nil {
		return providerMedia{}, err
	}
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", page)
	request.Header.Set("X-Requested-With", "XMLHttpRequest")
	var payloadBody []byte
	var lastErr error
	for attempt := 0; attempt < 2; attempt++ {
		response, reqErr := d.doCatalogRequestWithTimeout(request, 15*time.Second)
		if reqErr != nil {
			lastErr = reqErr
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(response.Body, 512<<10))
		response.Body.Close()
		if readErr != nil {
			lastErr = readErr
			continue
		}
		if response.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("vidorev get_player_params HTTP %d", response.StatusCode)
			continue
		}
		payloadBody = body
		lastErr = nil
		break
	}
	if lastErr != nil {
		return providerMedia{}, lastErr
	}
	var payload struct {
		SingleVideoURL string `json:"single_video_url"`
	}
	if err := json.Unmarshal(payloadBody, &payload); err != nil || payload.SingleVideoURL == "" {
		return providerMedia{}, errors.New("vidorev get_player_params 無播放參數")
	}
	embedMatch := reNjavIframeURL.FindStringSubmatch(payload.SingleVideoURL)
	if len(embedMatch) != 2 {
		return providerMedia{}, errors.New("vidorev 嵌入頁無 iframe")
	}
	embedURL := resolveProviderURL(page, embedMatch[1])
	return d.hayavEmbedPlayback(ctx, site, page, embedURL)
}

func (d *Downloader) hayavEdgeJWPlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	u := newEdgeUnlocker(d.cfg.dataDir)
	if !u.available() {
		return providerMedia{}, errors.New("Edge 解鎖僅限 Windows")
	}
	if err := u.ensureBrowser(ctx); err != nil {
		return providerMedia{}, err
	}
	defer u.shutdown()
	conn, err := dialCDP(u.wsHost, u.wsPath)
	if err != nil {
		return providerMedia{}, err
	}
	defer conn.close()
	if err := conn.call(ctx, "Page.enable", nil); err != nil {
		return providerMedia{}, err
	}
	if err := conn.call(ctx, "Network.enable", nil); err != nil {
		return providerMedia{}, err
	}
	origin := deriveOrigin(embedURL)
	if err := conn.call(ctx, "Network.setExtraHeaders", map[string]any{"headers": "Referer: " + origin + "\r\nOrigin: " + origin + "\r\n"}); err != nil {
		return providerMedia{}, err
	}
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": embedURL}); err != nil {
		return providerMedia{}, err
	}
	time.Sleep(12 * time.Second)
	playlistExpr := `(()=>{try{const el=document.querySelector("[id*=player],[id*=vplayer]")||document.getElementById("vplayer");const p=jwplayer(el&&el.id?el.id:"vplayer");p.play();const pl=p.getPlaylist()[0];return JSON.stringify({file:pl.file,levels:(pl.levels||[]).map(l=>l.url||l.file)});}catch(e){return "err:"+e.message;}})()`
	var lastErr error
	var lastFileURL string
	for attempt := 0; attempt < 3; attempt++ {
		res, evalErr := conn.evaluate(ctx, playlistExpr)
		if evalErr != nil {
			lastErr = evalErr
			continue
		}
		var payload struct {
			File   string   `json:"file"`
			Levels []string `json:"levels"`
		}
		if err := json.Unmarshal([]byte(res), &payload); err != nil {
			lastErr = fmt.Errorf("jwplayer playlist 解析失敗：%s", res)
			continue
		}
		for _, cand := range append([]string{payload.File}, payload.Levels...) {
			if !strings.HasPrefix(cand, "http") {
				continue
			}
			lastFileURL = cand
			playlist, err := d.hayavEdgeResponseBody(ctx, conn, cand)
			if err != nil {
				lastErr = err
				continue
			}
			return providerMedia{URL: cand, Referer: embedURL, Playlist: decodeDecimalByteStream(playlist)}, nil
		}
		if attempt < 2 {
			if navErr := conn.call(ctx, "Page.navigate", map[string]any{"url": embedURL}); navErr == nil {
				time.Sleep(8 * time.Second)
			}
		}
	}
	if lastFileURL != "" {
		request, reqErr := http.NewRequestWithContext(ctx, http.MethodGet, lastFileURL, nil)
		if reqErr == nil {
			request.Header.Set("User-Agent", userAgent)
			request.Header.Set("Referer", embedURL)
			response, httpErr := d.doCatalogRequestWithTimeout(request, 15*time.Second)
			if httpErr == nil {
				body, readErr := io.ReadAll(io.LimitReader(response.Body, 512<<10))
				response.Body.Close()
				if readErr == nil && response.StatusCode == http.StatusOK && strings.Contains(string(body), "#EXTM3U") {
					return providerMedia{URL: lastFileURL, Referer: embedURL, Playlist: decodeDecimalByteStream(string(body))}, nil
				}
				lastErr = fmt.Errorf("lplaygo m3u8 直抓 HTTP %d", response.StatusCode)
			} else {
				lastErr = httpErr
			}
		}
	}
	if lastErr != nil {
		return providerMedia{}, lastErr
	}
	return providerMedia{}, errors.New("lplaygo jwplayer 播放清單為空")
}

func (d *Downloader) hayavEdgeResponseBody(ctx context.Context, conn *cdpConn, fileURL string) (string, error) {
	target := strings.ReplaceAll(fileURL, `"`, `\"`)
	expression := `(async()=>{try{const response=await fetch("` + target + `");if(!response.ok)return "http "+response.status;return await response.text();}catch(e){return "err:"+e.message;}})()`
	fetchCtx, cancel := context.WithTimeout(ctx, 12*time.Second)
	defer cancel()
	body, fetchErr := conn.evaluate(fetchCtx, expression)
	if fetchErr == nil && !strings.HasPrefix(body, "http ") && !strings.HasPrefix(body, "err:") && strings.Contains(body, "#EXTM3U") {
		return body, nil
	}
	fetchDetail := "無回應"
	if fetchErr != nil {
		fetchDetail = fetchErr.Error()
	} else {
		fetchDetail = body
	}
	if err := conn.call(ctx, "Page.navigate", map[string]any{"url": fileURL}); err != nil {
		return "", fmt.Errorf("lplaygo m3u8 取流失敗：頁內 fetch %s；導航 %v", fetchDetail, err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		text, textErr := conn.evaluate(ctx, `(()=>{try{return document.body?document.body.innerText:"";}catch(e){return "";}})()`)
		if textErr == nil && strings.Contains(text, "#EXTM3U") {
			return text, nil
		}
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-time.After(2 * time.Second):
		}
	}
	return "", fmt.Errorf("lplaygo m3u8 取流失敗：頁內 fetch %s；導航後無播放清單", fetchDetail)
}

func (d *Downloader) hayavEmbedPlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	parsed, err := url.Parse(embedURL)
	host := ""
	if err == nil {
		host = strings.ToLower(parsed.Hostname())
	}
	switch {
	case strings.Contains(host, "vinovo"):
		return d.hayavVinovoPlayback(ctx, site, page, embedURL)
	case strings.Contains(host, "streamtape"):
		return d.hayavStreamtapePlayback(ctx, site, page, embedURL)
	case strings.Contains(host, "luplaylu") || strings.Contains(host, "lplaygo") || strings.Contains(host, "lulu") ||
		strings.Contains(host, "hglink") || strings.Contains(host, "tnmr"):
		return d.hayavLuplayluPlayback(ctx, site, page, embedURL)
	case strings.Contains(host, "mixdrop") || strings.Contains(host, "mxdrop"):
		return d.hayavMixdropPlayback(ctx, site, page, embedURL)
	}
	embedBody, err := d.fetchProviderText(ctx, embedURL, page)
	if err != nil {
		return providerMedia{}, err
	}
	return genericPlayback(ctx, d, site, embedURL, embedBody)
}

func (d *Downloader) hayavVinovoPlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	embedBody, err := d.fetchProviderText(ctx, embedURL, page)
	if err != nil {
		return providerMedia{}, err
	}
	tokenMatch := reVinovoMetaToken.FindStringSubmatch(embedBody)
	codeMatch := reVinovoFileCode.FindStringSubmatch(embedBody)
	baseMatch := reVinovoDataBase.FindStringSubmatch(embedBody)
	if len(tokenMatch) != 2 || len(codeMatch) != 2 {
		return genericPlayback(ctx, d, site, embedURL, embedBody)
	}
	streamToken := ""
	for _, apiBase := range []string{embedURL, "https://vinovo.to"} {
		form := url.Values{}
		form.Set("token", tokenMatch[1])
		form.Set("_t", strconv.FormatInt(time.Now().UnixMilli(), 10))
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, apiBase+"/api/file/url/"+codeMatch[1], strings.NewReader(form.Encode()))
		if err != nil {
			continue
		}
		request.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
		request.Header.Set("User-Agent", userAgent)
		request.Header.Set("Referer", embedURL)
		request.Header.Set("Origin", apiBase)
		request.Header.Set("X-Requested-With", "XMLHttpRequest")
		request.Header.Set("X-CSRF-Token", fmt.Sprintf("%x", md5.Sum([]byte(tokenMatch[1]))))
		response, err := d.doCatalogRequestWithTimeout(request, providerTimeout)
		if err != nil {
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(response.Body, 64<<10))
		response.Body.Close()
		if readErr != nil {
			continue
		}
		var payload struct {
			Status string `json:"status"`
			Token  string `json:"token"`
		}
		if err := json.Unmarshal(body, &payload); err != nil || payload.Status != "ok" || payload.Token == "" {
			continue
		}
		streamToken = payload.Token
		break
	}
	if streamToken == "" {
		return genericPlayback(ctx, d, site, embedURL, embedBody)
	}
	candidates := []providerMedia{{URL: "https://vinovo.to/stream/" + streamToken, Referer: embedURL}}
	if len(baseMatch) == 2 && baseMatch[1] != "" {
		candidates = append([]providerMedia{{URL: strings.TrimRight(baseMatch[1], "/") + "/stream/" + streamToken, Referer: embedURL}}, candidates...)
	}
	if parsed, parseErr := url.Parse(embedURL); parseErr == nil && parsed.Host != "" && !strings.Contains(strings.ToLower(parsed.Host), "vinovo.to") {
		candidates = append(candidates, providerMedia{URL: "https://" + parsed.Host + "/stream/" + streamToken, Referer: embedURL})
	}
	return site.resolveMedia(ctx, d, candidates)
}

func (d *Downloader) hayavStreamtapePlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	embedBody, err := d.fetchProviderText(ctx, embedURL, page)
	if err != nil {
		return providerMedia{}, err
	}
	for _, match := range reStreamtapeGetVideo.FindAllStringSubmatch(embedBody, -1) {
		for _, domain := range []string{"https://streamtape.net", "https://streamtape.com"} {
			candidateBody, err := d.fetchProviderText(ctx, domain+match[0], embedURL)
			if err != nil {
				continue
			}
			if urls := scanGenericMedia(embedURL, candidateBody); len(urls) > 0 {
				return site.resolveMedia(ctx, d, urls)
			}
		}
	}
	return genericPlayback(ctx, d, site, embedURL, embedBody)
}

func (d *Downloader) hayavLuplayluPlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	if media, err := d.hayavEdgeJWPlayback(ctx, site, page, embedURL); err == nil {
		return media, nil
	}
	fetchCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	embedBody, err := d.fetchProviderText(fetchCtx, embedURL, page)
	if err != nil {
		return providerMedia{}, err
	}
	if decoded := unpackJSPacker(embedBody); decoded != "" {
		if urls := scanGenericMedia(embedURL, decoded); len(urls) > 0 {
			return site.resolveMedia(ctx, d, urls)
		}
	}
	return genericPlayback(ctx, d, site, embedURL, embedBody)
}

func (d *Downloader) hayavMixdropPlayback(ctx context.Context, site directVideoSite, page, embedURL string) (providerMedia, error) {
	embedBody, err := d.fetchProviderText(ctx, embedURL, page)
	if err != nil {
		return providerMedia{}, err
	}
	csrfMatch := reMixdropCSRF.FindStringSubmatch(embedBody)
	refMatch := reMixdropRef.FindStringSubmatch(embedBody)
	if len(csrfMatch) == 2 && len(refMatch) == 2 {
		form := url.Values{}
		form.Set("csrf", csrfMatch[1])
		form.Set("ref", refMatch[1])
		for _, mixBase := range []string{"https://mxdrop.st", "https://mixdrop.to", "https://mixdrop.co", "https://mixdrop.ag"} {
			request, err := http.NewRequestWithContext(ctx, http.MethodPost, mixBase+"/ajax/embed-2/"+refMatch[1], strings.NewReader(form.Encode()))
			if err != nil {
				continue
			}
			request.Header.Set("Content-Type", "application/x-www-form-urlencoded; charset=UTF-8")
			request.Header.Set("User-Agent", userAgent)
			request.Header.Set("Referer", embedURL)
			request.Header.Set("Origin", mixBase)
			request.Header.Set("X-Requested-With", "XMLHttpRequest")
			request.Header.Set("X-CSRF-Token", csrfMatch[1])
			response, err := d.doCatalogRequestWithTimeout(request, providerTimeout)
			if err != nil {
				continue
			}
			body, readErr := io.ReadAll(io.LimitReader(response.Body, 512<<10))
			response.Body.Close()
			if readErr == nil {
				if urls := scanGenericMedia(embedURL, string(body)); len(urls) > 0 {
					return site.resolveMedia(ctx, d, urls)
				}
			}
		}
	}
	return genericPlayback(ctx, d, site, embedURL, embedBody)
}

func siteMediaURLMatches(site directVideoSite, body string) []string {
	if site.mediaURL == nil {
		return nil
	}
	return site.mediaURL.FindAllString(body, -1)
}

func hayavMirrorFallback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	for _, mirror := range []string{"hglink.to/e/", "dhcplay.com/e/", "masukestin.com/e/"} {
		match := strings.Contains(body, mirror)
		if !match {
			continue
		}
		start := strings.Index(body, mirror)
		tail := body[start+len(mirror):]
		end := strings.IndexAny(tail, "\"'<")
		if end <= 0 {
			continue
		}
		address := resolveProviderURL(page, mirror+tail[:end])
		if isProviderHTTPMediaURL(address) {
			return site.resolveMedia(ctx, d, []providerMedia{{URL: address, Referer: page}})
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func getavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	candidates := scanGenericMedia(page, body)
	if len(candidates) > 0 {
		return site.resolveMedia(ctx, d, candidates)
	}
	storage := reGetavStorageBase.FindStringSubmatch(body)
	if len(storage) != 2 {
		return providerMedia{}, errors.New("GetAV 詳情頁未提供播放地址")
	}
	indexBody, err := d.fetchProviderText(ctx, "https://static.worldstatic.com/index.txt", page)
	if err != nil {
		return providerMedia{}, errors.New("GetAV 索引檔不可用：" + err.Error())
	}
	if urls := scanGenericMedia(page, indexBody); len(urls) > 0 {
		return site.resolveMedia(ctx, d, urls)
	}
	return providerMedia{}, errors.New("GetAV 索引與詳情頁皆無可播放地址")
}

func bestjavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	config := reBestjavConfig.FindStringSubmatch(body)
	if len(config) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	jsonBody, ok := rc4DoubleDecode(page, page, config[1])
	if !ok {
		return genericPlayback(ctx, d, site, page, body)
	}
	urls := scanJSONMediaURLs(string(jsonBody))
	if len(urls) == 0 {
		return genericPlayback(ctx, d, site, page, body)
	}
	return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
}

func javdockPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	config := reBestjavConfig.FindStringSubmatch(body)
	if len(config) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	parsed, _ := url.Parse(page)
	slug := strings.Trim(parsed.Path, "/")
	key := slug + "_0x48107a"
	jsonBody, ok := rc4KeyDecode(key, config[1])
	if !ok {
		return genericPlayback(ctx, d, site, page, body)
	}
	urls := scanJSONMediaURLs(string(jsonBody))
	if len(urls) == 0 {
		return genericPlayback(ctx, d, site, page, body)
	}
	return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
}

func rc4KeyDecode(key string, configB64 string) ([]byte, bool) {
	raw, ok := decodeBase64String(configB64)
	if !ok {
		return nil, false
	}
	cipher, err := rc4.NewCipher([]byte(key))
	if err != nil {
		return nil, false
	}
	out := make([]byte, len(raw))
	cipher.XORKeyStream(out, raw)
	for left, right := 0, len(out)-1; left < right; left, right = left+1, right-1 {
		out[left], out[right] = out[right], out[left]
	}
	cipher2, err := rc4.NewCipher([]byte(key))
	if err != nil {
		return nil, false
	}
	cipher2.XORKeyStream(out, out)
	return out, json.Valid(out)
}

func rc4DoubleDecode(page, path, configB64 string) ([]byte, bool) {
	return rc4KeyDecode(base64.StdEncoding.EncodeToString([]byte(page+"?"+path)), configB64)
}

func njavPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	videoID := ""
	if match := reNjavVideoID.FindStringSubmatch(body); len(match) == 2 {
		videoID = match[1]
	} else if match := reNjavDataID.FindStringSubmatch(body); len(match) == 2 {
		videoID = match[1]
	}
	if videoID == "" {
		return genericPlayback(ctx, d, site, page, body)
	}
	api := site.base + "/api/v/" + videoID + "/videos"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, api, nil)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	req.Header.Set("X-Requested-With", "XMLHttpRequest")
	resp, err := d.client.Do(req)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	defer resp.Body.Close()
	apiBody, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	if urls := scanJSONMediaURLs(string(apiBody)); len(urls) > 0 {
		return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
	}
	if iframe := reNjavIframeURL.FindStringSubmatch(string(apiBody)); len(iframe) == 2 {
		iframeURL := resolveProviderURL(api, iframe[1])
		iframeBody, err := d.fetchProviderText(ctx, iframeURL, api)
		if err == nil {
			if match := reNjavPlayerM3U8.FindStringSubmatch(iframeBody); len(match) > 0 {
				return site.resolveMedia(ctx, d, []providerMedia{{URL: resolveProviderURL(iframeURL, match[0]), Referer: iframeURL}})
			}
			if match := reNjavPlayerFile.FindStringSubmatch(iframeBody); len(match) > 0 {
				return site.resolveMedia(ctx, d, []providerMedia{{URL: resolveProviderURL(iframeURL, match[0]), Referer: iframeURL, MimeType: "video/mp4"}})
			}
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func thanjuPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	match := reThanjuPlayLink.FindStringSubmatch(body)
	if len(match) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	playURL := resolveProviderURL(page, match[1])
	playBody, err := d.fetchProviderText(ctx, playURL, page)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	if encrypt := reThanjuEncrypt.FindStringSubmatch(playBody); len(encrypt) == 2 {
		switch encrypt[1] {
		case "1":
			if decoded, err := url.QueryUnescape(playBody); err == nil {
				if urls := scanGenericMedia(playURL, decoded); len(urls) > 0 {
					return site.resolveMedia(ctx, d, urls)
				}
			}
		case "2":
			if decoded := decodeEmbedB64(playBody); decoded != "" {
				if urls := scanGenericMedia(playURL, decoded); len(urls) > 0 {
					return site.resolveMedia(ctx, d, urls)
				}
			}
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func korPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	match := re3korPlayID.FindStringSubmatch(body)
	if len(match) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	playURL := site.base + "/?play=" + match[1]
	playBody, err := d.fetchProviderText(ctx, playURL, page)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	payload := re3korPayload.FindStringSubmatch(playBody)
	if len(payload) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	raw, ok := decodeBase64String(payload[1])
	if !ok || len(raw) < 32 {
		return genericPlayback(ctx, d, site, page, body)
	}
	iv := raw[:16]
	key := []byte("my-to-newhan-2025")
	for len(key) < 32 {
		key = append(key, 0)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	decrypted := make([]byte, len(raw)-16)
	cipher.NewCBCDecrypter(block, iv).CryptBlocks(decrypted, raw[16:])
	padding := int(decrypted[len(decrypted)-1])
	if padding > 0 && padding <= 16 {
		decrypted = decrypted[:len(decrypted)-padding]
	}
	if urls := scanJSONMediaURLs(string(decrypted)); len(urls) > 0 {
		return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
	}
	return genericPlayback(ctx, d, site, page, string(decrypted))
}

func av01Playback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	parsed, _ := url.Parse(page)
	id := strings.Trim(strings.TrimPrefix(parsed.Path, "/tw/video/"), "/")
	if id == "" {
		return genericPlayback(ctx, d, site, page, body)
	}
	storage := reGetavStorageBase.FindStringSubmatch(body)
	tokenV2 := reGeojTokenV2.FindStringSubmatch(body)
	expires := reGeojExpires.FindStringSubmatch(body)
	if len(storage) != 2 || len(tokenV2) != 2 || len(expires) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	geoURL := storage[1] + "/edge/geo.js?json=" + tokenV2[1] + "&expires=" + expires[1]
	geoBody, err := d.fetchProviderText(ctx, geoURL, page)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	access := reAv01Access.FindStringSubmatch(geoBody)
	if len(access) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	cdnURL := site.base + "/api/v1/videos/" + id + "/cdn-access"
	cdnReq, err := http.NewRequestWithContext(ctx, http.MethodGet, cdnURL, nil)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	cdnReq.Header.Set("X-Token-V2", tokenV2[1])
	cdnReq.Header.Set("X-Token-Expires", expires[1])
	cdnResp, err := d.client.Do(cdnReq)
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	defer cdnResp.Body.Close()
	cdnBody, err := io.ReadAll(io.LimitReader(cdnResp.Body, 1<<20))
	if err != nil {
		return genericPlayback(ctx, d, site, page, body)
	}
	if urls := scanJSONMediaURLs(string(cdnBody)); len(urls) > 0 {
		return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
	}
	hash := fmt.Sprintf("%x", sha256.Sum256([]byte(storage[1])))
	manifest := site.base + "/api/v1/videos/" + id + "/manifest/master.m3u8?hb=" + hash[:16] + "&token=" + access[1]
	return site.resolveMedia(ctx, d, []providerMedia{{URL: manifest, Referer: page}})
}

func tktubePlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	candidates := scanGenericMedia(page, body)
	sort.SliceStable(candidates, func(i, j int) bool {
		return tktubeQualityRank(candidates[i].URL) > tktubeQualityRank(candidates[j].URL)
	})
	if len(candidates) == 0 {
		return providerMedia{}, errors.New("TkTube 詳情頁未提供 MP4 播放地址")
	}
	candidates[0].MimeType = "video/mp4"
	candidates[0].Variants = candidates[1:]
	return candidates[0], nil
}

func tktubeQualityRank(address string) int {
	match := reTktubeFile.FindStringSubmatch(address)
	if len(match) != 3 {
		return 0
	}
	rank, err := strconv.Atoi(match[2])
	if err != nil {
		return 0
	}
	return rank
}

func ikanbotPlayback(ctx context.Context, d *Downloader, site directVideoSite, page, body string) (providerMedia, error) {
	current := reIkanbotCurrentID.FindStringSubmatch(body)
	mtype := reIkanbotMtype.FindStringSubmatch(body)
	token := reIkanbotToken.FindStringSubmatch(body)
	if len(current) != 2 || len(mtype) != 2 || len(token) != 2 {
		return genericPlayback(ctx, d, site, page, body)
	}
	raw := []byte(token[1])
	variants := [][]byte{raw[2:], raw[:len(raw)-2], raw[2:34]}
	if len(raw) >= 4 {
		offset := len(raw)%3 + 1
		if offset+8 <= len(raw) {
			variants = append(variants, raw[offset:offset+8])
		}
	}
	for _, candidate := range variants {
		apiURL := site.base + "/api/getResN?videoId=" + current[1] + "&mtype=" + mtype[1] + "&token=" + string(candidate)
		apiBody, err := d.fetchProviderText(ctx, apiURL, page)
		if err != nil {
			continue
		}
		if urls := scanJSONMediaURLs(apiBody); len(urls) > 0 {
			return site.resolveMedia(ctx, d, candidatesFromURLs(page, urls))
		}
		if generic := scanGenericMedia(page, apiBody); len(generic) > 0 {
			return site.resolveMedia(ctx, d, generic)
		}
	}
	return genericPlayback(ctx, d, site, page, body)
}

func validProviderCatalogID(id string) bool {
	if id == "" || len([]rune(id)) > 180 {
		return false
	}
	for _, r := range id {
		if r <= ' ' || r == '\n' || r == '\r' || r == '\t' {
			return false
		}
	}
	return true
}

func directVideoFallbackScope(source string) bool {
	switch source {
	case sourceHayav, sourceMissav, sourceHanime1:
		return true
	}
	return false
}

func hexToken(index int) string {

	if index < 0 || index > 15 {

		return ""

	}

	return strconv.FormatInt(int64(index), 16)

}
