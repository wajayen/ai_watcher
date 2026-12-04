package core

import (
	"context"
	"errors"
	"strings"
)

type hongguoRecommendationQuery struct {
	Genre     string   `json:"genre"`
	Offset    int      `json:"offset"`
	SessionID string   `json:"sessionId"`
	Seen      []string `json:"seen"`
	Cursor    string   `json:"cursor,omitempty"`
}

type hongguoRecommendationPage struct {
	Dramas     []Drama `json:"data"`
	NextOffset int     `json:"nextOffset"`
	SessionID  string  `json:"sessionId"`
	Cursor     string  `json:"cursor,omitempty"`
	HasMore    bool    `json:"hasMore"`
	Saved      bool    `json:"saved"`
}

func (query hongguoRecommendationQuery) validate() error {
	known := false
	for _, genre := range hongguoAppGenres {
		known = known || query.Genre == genre.key
	}
	if !known || query.Offset < 0 || query.Offset > 1_000_000 || len(query.SessionID) > 4096 || strings.ContainsAny(query.SessionID, "\r\n\x00") || len(query.Cursor) > 32768 || strings.ContainsAny(query.Cursor, "\r\n\x00") || len(query.Seen) > 540 {
		return errors.New("推荐分类或分页参数无效，请重新获取")
	}
	if query.Cursor != "" && !strings.HasPrefix(query.Cursor, "s1.") {
		return errors.New("红果推荐分页游标无效，请重新获取")
	}
	for _, id := range query.Seen {
		if !hongguoNumericID.MatchString(strings.TrimPrefix(id, "hongguo:")) {
			return errors.New("推荐分页含无效剧集 ID")
		}
	}
	return nil
}

func (downloader *Downloader) fetchHongguoRecommendations(ctx context.Context, query hongguoRecommendationQuery) (hongguoRecommendationPage, error) {
	page := hongguoRecommendationPage{Dramas: []Drama{}}
	if err := query.validate(); err != nil {
		return page, err
	}
	seen := make(map[string]bool, len(query.Seen))
	for _, id := range query.Seen {
		id = strings.TrimPrefix(id, "hongguo:")
		seen[id] = true
	}
	result, err := downloader.fetchHongguoGenrePage(ctx, query.Genre, query.Cursor)
	if err != nil {
		return page, err
	}
	if result == nil {
		return page, errors.New("紅果推薦未返回分頁資料")
	}
	category := ""
	for _, genre := range hongguoAppGenres {
		if genre.key == query.Genre {
			category = genre.name
			break
		}
	}
	for _, summary := range result.Items {
		drama := hongguoDramaFromSummary(summary, category)
		id := strings.TrimPrefix(drama.ID, "hongguo:")
		if drama.ID == "" || seen[id] {
			continue
		}
		seen[id] = true
		page.Dramas = append(page.Dramas, drama)
	}
	if result.HasMore && (result.Cursor == "" || len(page.Dramas) == 0) {
		return hongguoRecommendationPage{}, errors.New("红果推荐分页未前进，可重试或重新获取")
	}
	page.NextOffset = query.Offset + len(page.Dramas)
	page.HasMore, page.Cursor = result.HasMore, result.Cursor
	return page, ctx.Err()
}
