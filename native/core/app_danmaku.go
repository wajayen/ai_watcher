package core

import (
	"context"
	"errors"
	"fmt"
	"time"
)

const dandanDanmakuCacheTTL = 10 * time.Minute

func (engine *nativeEngine) nativeDanmaku(ctx context.Context, input nativeInput) (hongguoDanmakuPage, error) {
	if input.StartMS < 0 || input.DurationMS <= input.StartMS || input.DurationMS > danmakuMaxDurationMS {
		return hongguoDanmakuPage{}, errors.New("danmaku time range is invalid")
	}
	engine.mu.Lock()
	choice, exists := engine.playbacks[input.PlaybackSession]
	engine.mu.Unlock()
	if !exists || time.Since(choice.created) > 12*time.Hour {
		return hongguoDanmakuPage{}, errors.New("playback session has expired")
	}
	if choice.danmakuSeries != "" && choice.danmakuVideo != "" {
		page, err := engine.downloader.hongguoDanmaku(ctx, choice.danmakuSeries, choice.danmakuVideo, input.StartMS, input.DurationMS)
		if err == nil {
			return page, nil
		}
		fallback, fallbackErr := engine.danmakuFallback(ctx, choice, input.StartMS, input.DurationMS)
		if fallbackErr != nil {
			return hongguoDanmakuPage{}, err
		}
		fallback.EpisodeID = choice.danmakuVideo
		return fallback, nil
	}
	page, err := engine.danmakuFallback(ctx, choice, input.StartMS, input.DurationMS)
	if err != nil {
		return hongguoDanmakuPage{}, errors.New("this episode does not yet support danmaku")
	}
	page.EpisodeID = "dandanplay:" + page.EpisodeID
	return page, nil
}

// danmakuFallback matches DanDanPlay by series title and episode number.
func (engine *nativeEngine) danmakuFallback(ctx context.Context, choice nativePlaybackChoice, start, duration int64) (hongguoDanmakuPage, error) {
	if choice.danmakuTitle == "" {
		return hongguoDanmakuPage{}, errors.New("no series title available for danmaku matching")
	}
	key := fmt.Sprintf("%s:%s:%d:%d", choice.danmakuTitle, choice.danmakuEpisode, start, duration)
	engine.downloader.dandanMu.Lock()
	if entry, found := engine.downloader.dandanCache[key]; found && time.Now().Before(entry.expires) {
		engine.downloader.dandanMu.Unlock()
		return cloneDanmakuPage(entry.page), entry.err
	}
	engine.downloader.dandanMu.Unlock()
	page, err := engine.dandanMatchAndFetch(ctx, choice.danmakuTitle, choice.danmakuEpisode, start, duration)
	engine.downloader.dandanMu.Lock()
	engine.downloader.dandanCache[key] = hongguoDanmakuCacheEntry{page: page, err: err, expires: time.Now().Add(dandanDanmakuCacheTTL)}
	engine.downloader.dandanMu.Unlock()
	if err != nil {
		return hongguoDanmakuPage{}, err
	}
	return cloneDanmakuPage(page), nil
}

func (engine *nativeEngine) dandanMatchAndFetch(ctx context.Context, title, episode string, start, duration int64) (hongguoDanmakuPage, error) {
	episodes, err := engine.downloader.dandanMatchEpisode(ctx, title, episode)
	if err != nil {
		return hongguoDanmakuPage{}, err
	}
	page, err := engine.downloader.dandanDanmakuPage(ctx, episodes, start, duration)
	if err != nil {
		return hongguoDanmakuPage{}, err
	}
	page.Source = "dandanplay"
	return page, nil
}

