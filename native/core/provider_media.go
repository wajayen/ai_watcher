package core

import (
	"context"
	"fmt"
	"net/url"
	"strings"
	"time"
)

type providerMedia struct {
	MimeType    string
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
	case sourceGimyai:
		configured, fallback = d.cfg.GimyaiURL, gimyaiBaseURL
	case sourceMvffm:
		configured, fallback = d.cfg.MvffmURL, mvffmBaseURL
	case sourceDramasQ:
		fallback = "https://dramasq.io"
	case sourceDramaq:
		fallback = dramaqBaseURL
	case sourceChinaQ:
		fallback = "https://chinaq.fun"
	case sourceReelShort:
		fallback = reelshortBaseURL
	case sourceAVBebe:
		fallback = avbebeBaseURL
	case source18JAV:
		fallback = jav18BaseURL
	case sourceTinyAVideo:
		fallback = tinyAVideoBaseURL
	case sourceGimyAnime:
		fallback = gimyAnimeBaseURL
	case sourceJanime:
		fallback = janimeBaseURL
	case sourceXiaoyakankan:
		fallback = xiaoyakankanBaseURL
	case sourceAVJoy:
		fallback = avJoyBaseURL
	case sourceMissav:
		fallback = missavBaseURL
	case sourceJable:
		fallback = jableBaseURL
	case sourceHanime1:
		fallback = baseHanime1
	case source85xvideo:
		fallback = base85xvideo
	case sourceHohoj:
		fallback = baseHohoj
	case sourceJavninja:
		fallback = baseJavninja
	case sourceNjavtv:
		fallback = baseNjavtv
	case sourceSupjav:
		fallback = baseSupjav
	case sourceJavfilms:
		fallback = baseJavfilms
	case sourceGoodav17:
		fallback = baseGoodav17
	case sourceHayav:
		fallback = baseHayav
	case sourceGetav:
		fallback = baseGetav
	case sourceGgjave:
		fallback = baseGgjave
	case sourceBestjavporn:
		fallback = baseBestjavporn
	case sourceJavdock:
		fallback = baseJavdock
	case sourceNjav:
		fallback = baseNjav
	case sourceThanju:
		fallback = baseThanju
	case source3kor:
		fallback = base3kor
	case sourceAv01:
		fallback = baseAv01
	case sourceTktube:
		fallback = baseTktube
	case sourceYfsp:
		fallback = baseYfsp
	case sourceIkanbot:
		fallback = baseIkanbot
	default:
		fallback = "https://d2pypzndaqisk.cloudfront.net"
	}
	base := strings.TrimRight(firstNonEmpty(configured, fallback), "/")
	if source == sourceMvffm {
		if parsed, err := url.Parse(base); err == nil && strings.TrimRight(parsed.Path, "/") == "/movies" {
			parsed.Path = ""
			parsed.RawPath = ""
			base = strings.TrimRight(parsed.String(), "/")
		}
	}
	return base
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
	case host == "gimyai.tw" || host == "www.gimyai.tw":
		return sourceGimyai
	case host == "mvffm.net" || host == "www.mvffm.net":
		return sourceMvffm
	case host == "dramasq.io":
		return sourceDramasQ
	case host == "tw.dramaq.io" || host == "dramaq.io":
		return sourceDramaq
	case host == "gimy.tw" || host == "www.gimy.tw":
		return sourceGimyAnime
	case host == "janime.cc" || host == "www.janime.cc":
		return sourceJanime
	case host == "tw.xiaoyakankan.com" || host == "xiaoyakankan.com":
		return sourceXiaoyakankan
	case host == "missav.ws" || strings.HasSuffix(host, ".missav.ws"):
		return sourceMissav
	case host == "jable.tv" || strings.HasSuffix(host, ".jable.tv"):
		return sourceJable
	case host == "hanime1.me" || strings.HasSuffix(host, ".hanime1.me") || strings.HasSuffix(host, ".hembed.com"):
		return sourceHanime1
	case host == "85xvideo.com" || strings.HasSuffix(host, ".85xvideo.com"):
		return source85xvideo
	case host == "hohoj.tv" || strings.HasSuffix(host, ".hohoj.tv"):
		return sourceHohoj
	case host == "jav.ninja" || strings.HasSuffix(host, ".jav.ninja"):
		return sourceJavninja
	case host == "njavtv.com" || strings.HasSuffix(host, ".njavtv.com"):
		return sourceNjavtv
	case host == "supjav.com" || strings.HasSuffix(host, ".supjav.com") || host == "lk1.supremejav.com":
		return sourceSupjav
	case host == "javfilms.com" || strings.HasSuffix(host, ".javfilms.com"):
		return sourceJavfilms
	case host == "goodav17.com" || strings.HasSuffix(host, ".goodav17.com") || strings.HasPrefix(host, "video-") && strings.HasSuffix(host, ".ggjav.com"):
		return sourceGoodav17
	case host == "hayav.com" || strings.HasSuffix(host, ".hayav.com") || host == "hglink.to" || host == "masukestin.com" || host == "dhcplay.com":
		return sourceHayav
	case host == "getav.net" || strings.HasSuffix(host, ".getav.net") || host == "static.worldstatic.com":
		return sourceGetav
	case host == "ggjav.com" || strings.HasSuffix(host, ".ggjav.com"):
		return sourceGgjave
	case host == "www.bestjavporn.com" || strings.HasSuffix(host, ".bestjavporn.com"):
		return sourceBestjavporn
	case host == "www.javdock.com" || strings.HasSuffix(host, ".javdock.com"):
		return sourceJavdock
	case host == "www.njav.com" || strings.HasSuffix(host, ".njav.com"):
		return sourceNjav
	case host == "www.thanju.com" || strings.HasSuffix(host, ".thanju.com"):
		return sourceThanju
	case host == "3kor.com" || strings.HasSuffix(host, ".3kor.com"):
		return source3kor
	case host == "www.av01.media" || strings.HasSuffix(host, ".av01.media") || host == "cdn.av01.tv" || host == "files.iw01.xyz":
		return sourceAv01
	case host == "tktube.com" || strings.HasSuffix(host, ".tktube.com"):
		return sourceTktube
	case host == "www.yfsp.tv" || strings.HasSuffix(host, ".yfsp.tv"):
		return sourceYfsp
	case host == "www1.ikanbot.com" || strings.HasSuffix(host, ".ikanbot.com"):
		return sourceIkanbot
	case is18JavHost(host):
		return source18JAV
	case host == "www.reelshort.com" || host == "reelshort.com":
		return sourceReelShort
	case host == "chinaq.fun":
		return sourceChinaQ
	default:
		return ""
	}
}

func (d *Downloader) providerURLCandidates(raw string) []string {
	source := providerSourceForURL(raw)
	if source == "" || source == sourceHuangju || source == sourceGimyai || source == sourceMvffm || source == sourceDramasQ || source == sourceDramaq || source == sourceChinaQ || source == sourceXiaoyakankan || source == sourceGimyAnime || source == sourceJanime || source == sourceMissav || source == sourceJable || source == sourceHanime1 || source == source85xvideo || source == sourceHohoj || source == sourceJavninja || source == sourceNjavtv || source == sourceSupjav || source == sourceJavfilms || source == sourceGoodav17 || source == sourceHayav || source == sourceGetav || source == sourceGgjave || source == sourceBestjavporn || source == sourceJavdock || source == sourceNjav || source == sourceThanju || source == source3kor || source == sourceAv01 || source == sourceTktube || source == sourceYfsp || source == sourceIkanbot || source == sourceReelShort {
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
	if chapter.Source == "agedm" || strings.HasPrefix(task.DramaID, "agedm:") {
		return providerMedia{}, fmt.Errorf("該站源已移除")
	}
	adapter, hasAdapter := nativeProviderForSource(chapter.Source)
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
	if hasAdapter && adapter.playback != nil {
		resolved, err := adapter.resolvePlayback(ctx, d, task)
		if err != nil {
			if chapter.Source == sourceHuangguoAI {
				huangguoAPIError = wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
			} else {
				return providerMedia{}, wrapProviderPlaybackError(chapter.Source, providerPlaybackStageResolve, err)
			}
		} else {
			media = resolved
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
	if media.Playlist == "" && strings.HasSuffix(strings.ToLower(parsed.Path), ".m3u8") {
		playlist, finalURL, err := d.fetchMediaPlaylist(providerMediaContext(ctx, media.credentials), media.URL, media.Referer)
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
