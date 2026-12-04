package core

import (
	"context"
	"fmt"
	"net/url"
	"strconv"
	"strings"
	"time"
)

type providerMedia struct {
	credentials *providerMediaCredentials
	URL         string
	Referer     string
	Duration    time.Duration
	Playlist    string
	HLSKey      []byte
	CENCKey     []byte
	Quality     int
	Variants    []providerMedia
}

func (d *Downloader) providerBaseURL(source string) string {
	source = canonicalProviderSource(source)
	var configured, fallback string
	switch source {
	case sourceHuangguoAI:
		configured, fallback = d.cfg.HuangguoAIURL, huangguoAIBaseURL
	case sourceHuangguoVideo:
		configured, fallback = d.cfg.HuangguoVideoURL, huangguoVideoBaseURL
	case sourceHuangdou:
		configured, fallback = d.cfg.HuangdouURL, huangdouBaseURL
	case sourceHongguo:
		configured, fallback = d.cfg.HongguoURL, hongguoBaseURL
	case sourceHuangju:
		configured, fallback = d.cfg.HuangjuURL, huangjuBaseURL
	default:
		fallback = "https://d2pypzndaqisk.cloudfront.net"
	}
	return strings.TrimRight(firstNonEmpty(configured, fallback), "/")
}

func providerSourceForURL(raw string) string {
	parsed, err := url.Parse(raw)
	if err != nil {
		return ""
	}
	host := strings.ToLower(parsed.Hostname())
	switch {
	case host == "huangguoai.com" || strings.HasSuffix(host, ".ediayikma.cc") || strings.HasSuffix(host, ".agdkczeyx.cc"):
		return sourceHuangguoAI
	case host == "huangguo.video":
		return sourceHuangguoVideo
	case isHuangdouHost(host):
		return sourceHuangdou
	case host == "hongguoduanju.com" || host == "www.hongguoduanju.com":
		return sourceHongguo
	case host == "huangju.net" || host == "www.huangju.net" || host == "api.huangju.net":
		return sourceHuangju
	default:
		return ""
	}
}

func (d *Downloader) providerURLCandidates(raw string) []string {
	source := providerSourceForURL(raw)
	if source == "" || source == sourceHuangju {
		return []string{raw}
	}
	parsed, _ := url.Parse(raw)
	d.providerMu.Lock()
	preferred := d.providerHosts[source]
	d.providerMu.Unlock()
	var candidates []string
	seen := map[string]bool{}
	add := func(candidate string) {
		if candidate != "" && !seen[candidate] {
			seen[candidate] = true
			candidates = append(candidates, candidate)
		}
	}
	add(rehostProviderURL(parsed, preferred))
	configured := d.providerBaseURL(source)
	add(rehostProviderURL(parsed, configured))
	if source == sourceHuangdou {
		for _, candidate := range huangdouHosts {
			add(rehostProviderURL(parsed, candidate))
		}
		return candidates
	}
	if providerSourceForURL(configured) == "" {
		return candidates
	}
	switch source {
	case sourceHuangguoAI:
		for _, candidate := range huangguoAIBaseMirrors {
			add(rehostProviderURL(parsed, candidate))
		}
	case sourceHuangguoVideo:
		add(rehostProviderURL(parsed, huangguoVideoBaseURL))
	case sourceHongguo:
		add(rehostProviderURL(parsed, hongguoBaseURL))
	}
	return candidates
}

func isHuangdouHost(host string) bool {
	host = strings.ToLower(strings.TrimSpace(host))
	if host == "tideember.cc" || host == "xqjurgek.top" {
		return true
	}
	for _, candidate := range huangdouHosts {
		parsed, err := url.Parse(candidate)
		if err == nil && host == strings.ToLower(parsed.Hostname()) {
			return true
		}
	}
	return false
}

func (d *Downloader) resolveProviderMedia(ctx context.Context, task Task) (providerMedia, error) {
	chapter := task.Chapter
	chapter.Source = canonicalProviderSource(chapter.Source)
	if chapter.Source == "" {
		chapter.Source = sourceFromDramaID(task.DramaID)
	}
	if chapter.Source == sourceCloudFront {
		media, err := d.resolveLegacyMedia(ctx, task)
		return media, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
	}
	if chapter.Source == sourceHuangju {
		media, err := d.resolveHuangjuMedia(ctx, task)
		return media, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
	}
	if strings.HasPrefix(chapter.VideoURL, "hongguo-cenc://") {
		media, err := d.resolveHongguoMedia(ctx, task)
		return media, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
	}
	if chapter.PageURL == "" && (chapter.Source == sourceHuangguoAI || chapter.Source == sourceHuangguoVideo) {
		if source, sourceID, valid := splitProviderDramaID(task.DramaID); valid {
			_, chapters, err := d.GetHuangguoChapters(ctx, source, sourceID)
			if err != nil {
				return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageRefresh,
					fmt.Errorf("刷新舊任務播放地址失敗：%w", err))
			}
			matched := false
			for _, fresh := range chapters {
				if fresh.ID == chapter.ID {
					chapter = fresh
					matched = true
					break
				}
			}
			if !matched {
				return providerMedia{}, fmt.Errorf("原章节已变化，请更新该合集后重新下载")
			}
		}
	}
	media := providerMedia{URL: chapter.VideoURL, Referer: firstNonEmpty(chapter.Referer, d.providerBaseURL(chapter.Source)+"/")}
	var huangguoAPIError error
	if chapter.Source == sourceHuangguoAI {
		_, sourceID, valid := splitProviderDramaID(task.DramaID)
		if valid {
			sequence := episodeIndex(chapter.EpisodeString(task.Index), task.Index)
			if sequence > 0 {
				media, huangguoAPIError = d.resolveHuangguoAIPlayback(ctx, sourceID, sequence)
			} else {
				huangguoAPIError = fmt.Errorf("黃果 AI 集數無效")
			}
		} else {
			huangguoAPIError = fmt.Errorf("黃果 AI 劇集 ID 無效")
		}
	}
	if chapter.Source == sourceHuangdou {
		_, sourceID, valid := splitProviderDramaID(task.DramaID)
		if valid {
			sequence, err := strconv.Atoi(chapter.EpisodeString(task.Index))
			if err != nil || sequence < 1 {
				return providerMedia{}, fmt.Errorf("黄豆集数无效")
			}
			client := newHuangdouAPIClient(d)
			media, err = d.resolveHuangdouPlayback(ctx, client, sourceID, sequence)
			if err != nil {
				return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
			}
			media.Referer = client.host + "/"
		}
	}
	if chapter.PageURL != "" && (chapter.Source == sourceHuangguoAI && huangguoAPIError != nil || chapter.Source == sourceHuangguoVideo) {
		responses := &playbackResponseURLs{}
		pageContext := context.WithValue(ctx, playbackResponseURLsKey{}, responses)
		body, err := d.fetchProviderText(pageContext, chapter.PageURL, media.Referer)
		if err != nil {
			if chapter.Source == sourceHuangguoAI && huangguoAPIError != nil {
				err = fmt.Errorf("播放 API 失敗：%v；章節頁回退解析失敗：%w", huangguoAPIError, err)
			}
			return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageEpisode, err)
		}
		pageURL := chapter.PageURL
		if actual, ok := responses.values.Load(chapter.PageURL); ok {
			pageURL = actual.(string)
		}
		if chapter.Source == sourceHuangguoAI {
			if pageMedia := parseAIVideoURL(body, pageURL); pageMedia != "" {
				media.URL = pageMedia
				huangguoAPIError = nil
			}
		} else {
			media.URL = parseDataHLS(body, pageURL)
		}
		media.Referer = pageURL
	}
	if !isProviderHTTPMediaURL(media.URL) {
		if huangguoAPIError != nil {
			return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageAddress,
				fmt.Errorf("未返回有效播放地址：%w", huangguoAPIError))
		}
		return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageAddress,
			fmt.Errorf("未返回有效播放地址，請刷新分集或確認站點存取權限"))
	}
	parsed, _ := url.Parse(media.URL)
	if strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") {
		playlist, finalURL, err := d.fetchMediaPlaylist(ctx, media.URL, media.Referer)
		if err != nil {
			return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStagePlaylist,
				fmt.Errorf("取得播放清單失敗：%w", err))
		}
		if !strings.HasPrefix(strings.TrimSpace(strings.TrimPrefix(playlist, "\ufeff")), "#EXTM3U") {
			return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStagePlaylist,
				fmt.Errorf("站點未回傳有效 M3U8，可能需要登入或連結已失效"))
		}
		if duration := m3u8Duration(playlist); duration > 0 {
			media.Duration = duration
		}
		media.Playlist = playlist
		media.URL = finalURL
	}
	return media, nil
}
