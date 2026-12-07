package core

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"path"
	"strings"
	"sync"
)

const nativeMoviePlayableFilterVersion = 1

var errMovieNoPlaybackRoute = errors.New("未找到可播放線路")
var errMovieInvalidPlaybackAddress = errors.New("未從播放頁解析到有效串流地址")

func isMovieCatalogSource(source string) bool {
	source = canonicalProviderSource(source)
	return source == sourceGimyai || source == sourceMvffm
}

func (result nativeCatalogResult) rejectsMovie(id string) bool {
	for _, rejected := range result.filteredMovieIDs {
		if rejected == id {
			return true
		}
	}
	return false
}

func (result nativeCatalogResult) withoutRejectedMovies(items []nativeDrama) []nativeDrama {
	if len(result.filteredMovieIDs) == 0 {
		return items
	}
	filtered := make([]nativeDrama, 0, len(items))
	for _, item := range items {
		if !result.rejectsMovie(item.ID) {
			filtered = append(filtered, item)
		}
	}
	return filtered
}

func (engine *nativeEngine) movieCatalogFilterVersion(source string) int {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	return engine.catalogStates[source].MovieFilterVersion
}

func (engine *nativeEngine) filterPlayableMovieItems(ctx context.Context, source string, items []nativeDrama) ([]nativeDrama, []string, bool, error) {
	return engine.filterPlayableMovieItemsProgress(ctx, source, items, nil)
}

func (engine *nativeEngine) filterPlayableMovieItemsProgress(ctx context.Context, source string, items []nativeDrama, publish func([]nativeDrama)) ([]nativeDrama, []string, bool, error) {
	if !isMovieCatalogSource(source) || len(items) == 0 {
		return items, nil, true, nil
	}
	type filterResult struct {
		index    int
		playable bool
		err      error
	}
	results := make([]filterResult, len(items))
	jobs := make(chan int, len(items))
	for index := range items {
		jobs <- index
	}
	close(jobs)
	var workers sync.WaitGroup
	workerCount := min(4, len(items))
	completed := make(chan filterResult, workerCount)
	for range workerCount {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for index := range jobs {
				if ctx.Err() != nil {
					return
				}
				playable, err := engine.downloader.movieHasPlayableSource(ctx, source, items[index])
				completed <- filterResult{index: index, playable: playable, err: err}
			}
		}()
	}

	go func() {
		workers.Wait()
		close(completed)
	}()
	ready := make([]bool, len(items))
	preview := make([]nativeDrama, 0, 12)
	next := 0
	for result := range completed {
		results[result.index] = result
		ready[result.index] = true
		if publish == nil || len(preview) == cap(preview) {
			continue
		}
		before := len(preview)
		for next < len(items) && ready[next] && len(preview) < cap(preview) {
			if results[next].playable {
				preview = append(preview, items[next])
			}
			next++
		}
		if len(preview) > before && next < len(items) {
			publish(preview)
		}
	}
	if err := ctx.Err(); err != nil {
		return nil, nil, false, err
	}

	filtered := make([]nativeDrama, 0, len(items))
	rejected := make([]string, 0)
	complete := true
	for index, item := range items {
		if results[index].err != nil {
			complete = false
		}
		if results[index].playable {
			filtered = append(filtered, item)
		} else if item.ID != "" {
			rejected = append(rejected, item.ID)
		}
	}
	return filtered, rejected, complete, nil
}

func (d *Downloader) movieHasPlayableSource(ctx context.Context, source string, drama nativeDrama) (bool, error) {
	source = canonicalProviderSource(source)
	_, sourceID, valid := splitProviderDramaID(drama.ID)
	if !valid {
		sourceID = cleanID(drama.SourceID)
		if sourceID == "" {
			return false, nil
		}
	}
	adapter, exists := nativeProviderForSource(source)
	if !exists || adapter.detail == nil {
		return false, nil
	}
	_, _, chapters, err := adapter.detailDrama(ctx, d, sourceID)
	if err != nil {
		if errors.Is(err, errMovieNoPlaybackRoute) {
			return false, nil
		}
		return false, err
	}
	var lastError error
	for _, chapter := range chapters {
		if err := ctx.Err(); err != nil {
			return false, err
		}
		media := providerMedia{}
		if source == sourceMvffm {
			media = providerMedia{URL: chapter.VideoURL, Referer: firstNonEmpty(chapter.Referer, d.providerBaseURL(source)+"/")}
		} else {
			media, err = d.resolveGimyaiMedia(ctx, Task{
				DramaID: providerDramaID(source, sourceID),
				Chapter: chapter,
				Index:   1,
			})
			if err != nil {
				if errors.Is(err, errMovieInvalidPlaybackAddress) {
					continue
				}
				lastError = err
				continue
			}
		}
		playable, err := d.validateMovieMediaAddress(ctx, media)
		if err != nil {
			lastError = err
			continue
		}
		if playable {
			return true, nil
		}
	}
	if lastError != nil {
		return false, lastError
	}
	return false, nil
}

func (d *Downloader) validateMovieMediaAddress(ctx context.Context, media providerMedia) (bool, error) {
	if !isProviderHTTPMediaURL(media.URL) {
		return false, nil
	}
	parsed, err := url.Parse(media.URL)
	if err != nil {
		return false, nil
	}
	if strings.EqualFold(path.Ext(parsed.Path), ".mp4") {
		request, err := http.NewRequestWithContext(ctx, http.MethodGet, media.URL, nil)
		if err != nil {
			return false, err
		}
		request.Header.Set("Referer", media.Referer)
		request.Header.Set("Range", "bytes=0-0")
		response, err := d.doMediaRequest(request)
		if err != nil {
			return false, err
		}
		defer response.Body.Close()
		if response.StatusCode != http.StatusOK && response.StatusCode != http.StatusPartialContent {
			return false, d.catalogResponseError(request, response, nil)
		}
		if strings.HasPrefix(strings.ToLower(response.Header.Get("Content-Type")), "text/html") {
			return false, nil
		}
		body, err := io.ReadAll(io.LimitReader(response.Body, 1))
		return len(body) == 1 && err == nil, err
	}
	playlist, _, err := d.fetchMediaPlaylist(ctx, media.URL, media.Referer)
	if err != nil {
		return false, err
	}
	playlist = strings.TrimSpace(strings.TrimPrefix(playlist, "\ufeff"))
	return strings.HasPrefix(playlist, "#EXTM3U"), nil
}
