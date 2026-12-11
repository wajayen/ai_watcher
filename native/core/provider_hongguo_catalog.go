package core

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/beilunyang/openhongguo/sdk"
	"github.com/beilunyang/openhongguo/sdk/model"
)

var hongguoAppGenres = []struct {
	key  string
	name string
}{
	{key: "short_play", name: "真人剧"},
	{key: "comic_series", name: "漫剧"},
	{key: "ai_series", name: "AI剧"},
}

type libraryMoreKey struct{}

type libraryUpdateKey struct{}

type libraryKnownKey struct{}

func (downloader *Downloader) fetchHongguoAppCatalog(ctx context.Context) ([]Drama, error) {
	return downloader.fetchHongguoAppCatalogCategory(ctx, "")
}

func (downloader *Downloader) fetchHongguoAppCatalogCategory(ctx context.Context, category string) ([]Drama, error) {
	genres := hongguoAppGenres
	if category != "" {
		genres = nil
		for _, genre := range hongguoAppGenres {
			if genre.key == category {
				genres = append(genres, genre)
			}
		}
		if len(genres) == 0 {
			return nil, errors.New("红果分类无效")
		}
	}
	feedKey := func(key string) string {
		if category != "" {
			return "category:" + key
		}
		return key
	}
	client := downloader.hongguoClient()
	client.catalogMu.Lock()
	defer client.catalogMu.Unlock()
	openhg, err := downloader.openhgLazy()
	if err != nil {
		return nil, err
	}
	more, _ := ctx.Value(libraryMoreKey{}).(bool)
	update, _ := ctx.Value(libraryUpdateKey{}).(bool)
	known, _ := ctx.Value(libraryKnownKey{}).(map[string]bool)
	state := downloader.hongguoCatalogSnapshot()
	pageLimit := downloader.cfg.MaxPagesPerSort
	if pageLimit < 1 {
		pageLimit = defaultConfig().MaxPagesPerSort
	}
	if pageLimit > 200 {
		pageLimit = 200
	}
	headLimit := min(pageLimit, 3)
	roundLimit := pageLimit
	if update {
		roundLimit += headLimit
	}
	type feedScan struct {
		cursor hongguoCatalogCursor
		tail   hongguoCatalogCursor
		head   bool
		done   bool
		pages  int
	}
	scans := make([]feedScan, len(genres))
	for index, genre := range genres {
		cursor := state.Feeds[feedKey(genre.key)]
		if !more && cursor.Initialized {
			scans[index].head = true
			scans[index].tail = cursor
		} else {
			scans[index].cursor = cursor
			scans[index].done = cursor.Exhausted
		}
	}
	seen := map[string]int{}
	var dramas []Drama
	var failures []error
	for round := 0; round < roundLimit; round++ {
		active := false
		for index, genre := range genres {
			scan := &scans[index]
			if scan.done || !scan.head && scan.pages >= pageLimit {
				continue
			}
			if err := ctx.Err(); err != nil {
				return dramas, err
			}
			active = true
			cursor := scan.cursor
			if age := time.Since(cursor.UpdatedAt); age < 0 || age > 30*time.Minute {
				cursor = hongguoCatalogCursor{}
			}
			var items []Drama
			var nextCursor hongguoCatalogCursor
			var pageErr error
			newItems := 0
			for attempt := 0; attempt < 2; attempt++ {
				items = nil
				page, requestErr := openhg.ShortFilter(ctx, sdk.ShortFilterQuery{
					Selections: map[string][]string{"genre": {genre.key}},
					Cursor:     cursor.SDKCursor,
				})
				pageErr = requestErr
				if pageErr == nil {
					if page == nil {
						pageErr = errors.New("红果分类分页游标无效")
					} else {
						for _, summary := range page.Items {
							drama := hongguoDramaFromSummary(summary, genre.name)
							if drama.ID == "" {
								continue
							}
							items = append(items, drama)
						}
						if page.HasMore && page.Cursor == "" {
							pageErr = errors.New("红果分类分页游标无效")
						} else if len(page.Items) > 0 && len(items) == 0 {
							pageErr = errors.New("红果分类未返回可识别的剧集")
						} else if page.HasMore && len(items) == 0 {
							pageErr = errors.New("红果分类分页没有新剧集")
						} else {
							nextCursor = cursor
							nextCursor.SDKCursor = page.Cursor
							nextCursor.Offset += len(items)
							nextCursor.Initialized = true
							nextCursor.Exhausted = !page.HasMore
							nextCursor.UpdatedAt = time.Now()
							if len(items) > 0 {
								nextCursor.LastID = items[len(items)-1].ID
								ids := make([]string, 0, len(items))
								for _, item := range items {
									ids = append(ids, item.ID)
								}
								sort.Strings(ids)
								nextCursor.PageSignature = fmt.Sprintf("%x", sha256.Sum256([]byte(strings.Join(ids, "\n"))))
							}
							if page.HasMore && nextCursor.PageSignature == cursor.PageSignature {
								pageErr = errors.New("紅果分類分頁沒有前進，請重新載入")
							}
						}
					}
				}
				if pageErr == nil || attempt > 0 || cursor.SDKCursor == "" || ctx.Err() != nil || requestErr == nil && page != nil && page.HasMore && page.Cursor == "" {
					break
				}
				cursor.SDKCursor, cursor.PageSignature = "", ""
			}

			for _, drama := range items {
				if !known[drama.ID] {
					newItems++
				}
				if position, exists := seen[drama.ID]; exists {
					dramas[position] = mergeDramaMetadata(drama, dramas[position])
				} else {
					seen[drama.ID] = len(dramas)
					dramas = append(dramas, drama)
				}
			}
			if err := ctx.Err(); err != nil {
				return dramas, err
			}
			if pageErr != nil {
				reportLibraryProgress(ctx, sourceHongguo, items, nil, false)
				failures = append(failures, fmt.Errorf("%s: %w", genre.name, pageErr))
				scan.done = true
				continue
			}
			cursor = nextCursor
			scan.pages++
			scan.cursor = cursor
			scan.done = cursor.Exhausted
			checkpoint := cursor
			if scan.head && newItems == 0 && !cursor.Exhausted {
				scan.done = true
				if scan.tail.Exhausted || scan.tail.Offset >= cursor.Offset {
					checkpoint = scan.tail
				}
			}
			if scan.head && (scan.done || scan.pages >= headLimit) {
				scan.done = true
				if update && !checkpoint.Exhausted {

					scan.cursor = checkpoint
					scan.head, scan.done, scan.pages = false, false, 0
				}
			}
			client.mu.Lock()
			client.state.Feeds[feedKey(genre.key)] = checkpoint
			client.mu.Unlock()
			reportLibraryProgress(ctx, sourceHongguo, items, nil, false)
		}
		if !active {
			break
		}
	}
	sort.SliceStable(dramas, func(left, right int) bool { return dramas[left].DisplayTitle() < dramas[right].DisplayTitle() })
	return dramas, errors.Join(failures...)
}

func hongguoDramaFromSummary(summary model.SeriesSummary, category string) Drama {
	sourceID := strings.TrimSpace(summary.ID)
	title := strings.TrimSpace(summary.Title)
	if !hongguoNumericID.MatchString(sourceID) || title == "" {
		return Drama{}
	}
	episodes := ""
	if summary.EpisodeCount > 0 {
		episodes = strconv.Itoa(summary.EpisodeCount)
	}
	return Drama{
		ID: providerDramaID(sourceHongguo, sourceID), Source: sourceHongguo, SourceID: sourceID,
		Title: title, Name: title, Desc: summary.Description, Intro: summary.Description,
		Cover: summary.CoverURL, CoverURL: summary.CoverURL, TotalEpisode: episodes, EpisodeCount: episodes,
		CategoryName: firstNonEmpty(category, summary.Category), ChannelName: "紅果",
	}
}

func (downloader *Downloader) fetchHongguoGenrePage(ctx context.Context, genre string, cursor string) (*model.ShortFilterPage, error) {
	client, err := downloader.openhgLazy()
	if err != nil {
		return nil, err
	}
	return client.ShortFilter(ctx, sdk.ShortFilterQuery{
		Selections: map[string][]string{"genre": {genre}},
		Cursor:     cursor,
	})
}
