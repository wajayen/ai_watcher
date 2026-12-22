package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"sort"
	"strconv"
	"strings"
	"time"
)

var errPlaybackCredentialsExpired = errors.New("播放凭证已过期，请重新解析播放")

const nativeRouteWindowLimit = 10

type nativeRouteSample struct {
	OK bool      `json:"ok"`
	MS int64     `json:"ms"`
	At time.Time `json:"at"`
}

type nativeRouteWindow struct {
	Samples []nativeRouteSample `json:"samples"`
}

func (window *nativeRouteWindow) observe(ok bool, milliseconds int64) {
	window.Samples = append(window.Samples, nativeRouteSample{OK: ok, MS: milliseconds, At: time.Now()})
	if len(window.Samples) > nativeRouteWindowLimit {
		window.Samples = window.Samples[len(window.Samples)-nativeRouteWindowLimit:]
	}
}

type nativeRouteTelemetry struct {
	Samples   int
	Successes int
	LatencyMS int64
}

func (window nativeRouteWindow) telemetry() nativeRouteTelemetry {
	if len(window.Samples) == 0 {
		return nativeRouteTelemetry{}
	}
	successes := 0
	var latency int64
	for _, sample := range window.Samples {
		if sample.OK {
			successes++
		}
		latency += sample.MS
	}
	return nativeRouteTelemetry{Samples: len(window.Samples), Successes: successes, LatencyMS: latency / int64(len(window.Samples))}
}

func nativeRouteBetter(a, b nativeRouteTelemetry) bool {
	if a.Samples == 0 || b.Samples == 0 {
		return false
	}
	rateA := float64(a.Successes) / float64(a.Samples)
	rateB := float64(b.Successes) / float64(b.Samples)
	if rateA != rateB {
		return rateA > rateB
	}
	return a.LatencyMS < b.LatencyMS
}

type nativePlaybackChoice struct {
	danmakuSeries string
	danmakuVideo  string
	danmakuTitle   string
	danmakuEpisode string
	media         []providerMedia
	index         int
	qualities     []int
	streamSession string
	created       time.Time
}

func nativePlaybackChoices(media providerMedia, quality int, windows map[string]nativeRouteWindow) nativePlaybackChoice {
	choice := nativePlaybackChoice{qualities: []int{}}
	seen := map[string]bool{}
	qualities := map[int]bool{}
	for _, option := range append([]providerMedia{media}, media.Variants...) {
		if !isProviderHTTPMediaURL(option.URL) {
			continue
		}
		identity := option.URL + "\x00" + option.Referer + "\x00" + hex.EncodeToString(option.CENCKey) + "\x00" + hex.EncodeToString(option.HLSKey)
		if seen[identity] {
			continue
		}
		seen[identity] = true
		option.Variants = nil
		choice.media = append(choice.media, option)
		if option.Quality > 0 {
			qualities[option.Quality] = true
		}
	}
	scores := map[int]nativeRouteTelemetry{}
	for key, window := range windows {
		if qualityValue, err := strconv.Atoi(key); err == nil && qualityValue > 0 {
			scores[qualityValue] = window.telemetry()
		}
	}
	byQuality := map[int][]int{}
	for index, option := range choice.media {
		byQuality[option.Quality] = append(byQuality[option.Quality], index)
	}
	var tiers []int
	for qualityValue := range byQuality {
		tiers = append(tiers, qualityValue)
	}
	if quality > 0 {
		sort.Slice(tiers, func(i, j int) bool {
			return nativeQualityPreferred(tiers[i], tiers[j], quality)
		})
	} else {
		var telemetryTiers, plainTiers []int
		for _, qualityValue := range tiers {
			if scores[qualityValue].Samples > 0 {
				telemetryTiers = append(telemetryTiers, qualityValue)
			} else {
				plainTiers = append(plainTiers, qualityValue)
			}
		}
		sort.Slice(telemetryTiers, func(i, j int) bool {
			return nativeRouteBetter(scores[telemetryTiers[i]], scores[telemetryTiers[j]])
		})
		sort.Slice(plainTiers, func(i, j int) bool {
			return nativeQualityPreferred(plainTiers[i], plainTiers[j], 0)
		})
		tiers = append(telemetryTiers, plainTiers...)
	}
	ordered := make([]providerMedia, 0, len(choice.media))
	for _, qualityValue := range tiers {
		for _, index := range byQuality[qualityValue] {
			ordered = append(ordered, choice.media[index])
		}
	}
	choice.media = ordered
	for value := range qualities {
		choice.qualities = append(choice.qualities, value)
	}
	sort.Sort(sort.Reverse(sort.IntSlice(choice.qualities)))
	return choice
}

func (engine *nativeEngine) nativeOpenPlayback(ctx context.Context, choice nativePlaybackChoice) (nativePlan, error) {
	if err := ctx.Err(); err != nil {
		return nativePlan{}, err
	}
	if choice.index < 0 || choice.index >= len(choice.media) {
		return nativePlan{}, errors.New("该集没有其他可用的播放线路")
	}
	media := engine.downloader.prepareMediaType(ctx, choice.media[choice.index])
	choice.media[choice.index] = media
	var err error
	if !isProviderHTTPMediaURL(media.URL) {
		return nativePlan{}, errors.New("站源未返回有效的播放地址")
	}
	tokenBytes := make([]byte, 24)
	if _, err := rand.Read(tokenBytes); err != nil {
		return nativePlan{}, errors.New("无法初始化播放会话")
	}
	plan := nativePlan{
		MimeType:   media.MimeType,
		DurationMS: media.Duration.Milliseconds(),
		DanmakuID:  choice.danmakuVideo,
		URL:        media.URL, Headers: map[string]string{"User-Agent": userAgent, "Referer": media.Referer},
		Key: hex.EncodeToString(media.CENCKey), Quality: media.Quality, Qualities: choice.qualities,
		RouteIndex: choice.index, RouteCount: len(choice.media), Session: hex.EncodeToString(tokenBytes),
	}
	if media.credentials != nil && !media.credentials.expires.IsZero() {
		if !time.Now().Before(media.credentials.expires) {
			return nativePlan{}, errPlaybackCredentialsExpired
		}
		plan.ExpiresAt = media.credentials.expires.UnixMilli()
	}
	choice.streamSession = ""
	{
		engine.mu.Lock()
		if engine.stream == nil {
			engine.stream, err = newNativeStreamServer(engine.downloader)
		}
		stream := engine.stream
		engine.mu.Unlock()
		if err != nil {
			return nativePlan{}, err
		}
		plan.URL, choice.streamSession = stream.nativeOpen(media)
	}
	choice.created = time.Now()
	engine.mu.Lock()
	if engine.playbacks == nil {
		engine.playbacks = map[string]nativePlaybackChoice{}
	}
	var expired []string
	for token, old := range engine.playbacks {
		if time.Since(old.created) > 12*time.Hour {
			expired = append(expired, old.streamSession)
			delete(engine.playbacks, token)
		}
	}
	if len(engine.playbacks) >= 8 {
		oldest := ""
		for token, old := range engine.playbacks {
			if oldest == "" || old.created.Before(engine.playbacks[oldest].created) {
				oldest = token
			}
		}
		expired = append(expired, engine.playbacks[oldest].streamSession)
		delete(engine.playbacks, oldest)
	}
	engine.playbacks[plan.Session] = choice
	stream := engine.stream
	engine.mu.Unlock()
	if stream != nil {
		for _, token := range expired {
			stream.nativeRelease(token)
		}
	}
	if err := ctx.Err(); err != nil {
		engine.nativeReleasePlayback(plan.Session)
		return nativePlan{}, err
	}
	return plan, nil
}

func (engine *nativeEngine) nativeNextPlayback(ctx context.Context, session string) (nativePlan, error) {
	engine.mu.Lock()
	choice, exists := engine.playbacks[session]
	engine.mu.Unlock()
	if !exists {
		return nativePlan{}, errors.New("播放线路已失效，请重新解析播放")
	}
	choice.index++
	return engine.nativeOpenPlayback(ctx, choice)
}

func (engine *nativeEngine) nativeReleasePlayback(session string) {
	if strings.HasPrefix(session, "local-read:") {
		engine.downloads.releaseRead(session)
		return
	}
	engine.mu.Lock()
	choice, exists := engine.playbacks[session]
	delete(engine.playbacks, session)
	stream := engine.stream
	engine.mu.Unlock()
	if exists && stream != nil && choice.streamSession != "" {
		stream.nativeRelease(choice.streamSession)
	}
}
