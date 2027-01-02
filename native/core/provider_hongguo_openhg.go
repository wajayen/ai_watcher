package core

import (
	"bytes"
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/beilunyang/openhongguo/adapters"
	"github.com/beilunyang/openhongguo/sdk"
	"github.com/beilunyang/openhongguo/sdk/model"
)

type openhgPlaybackClient struct {
	client *sdk.Client
}

type openhgHTTPTransport struct {
	cookie string
	client *http.Client
}

func guestCookieAllowed(value string) bool {
	lower := strings.ToLower(value)
	if strings.Contains(lower, "session") || strings.Contains(lower, "odin_tt") {
		return false
	}
	return strings.Contains(value, "passport_csrf_token=;") &&
		strings.Contains(value, "install_id=") &&
		strings.Contains(value, "ttreq=")
}

func (d *Downloader) hongguoLoginCookie() string {
	d.hongguoCookieMu.Lock()
	defer d.hongguoCookieMu.Unlock()
	return d.hongguoCookie
}

func (d *Downloader) openhgSignerConfig() (string, string) {
	d.openhgSignerMu.Lock()
	defer d.openhgSignerMu.Unlock()
	return d.openhgSignerURL, d.openhgSignerToken
}

func (t openhgHTTPTransport) Do(ctx context.Context, req *sdk.Request) (*sdk.Response, error) {
	if req == nil {
		return nil, errors.New("請求为空")
	}
	for k, v := range req.Headers {
		if t.cookie == "" && (strings.EqualFold(k, "Authorization") || (strings.EqualFold(k, "Cookie") && !guestCookieAllowed(v))) {
			return nil, fmt.Errorf("%w: credential header refused", sdk.ErrAuthenticationRequired)
		}
	}
	var body io.Reader
	if t.cookie != "" {
		hasCookie := false
		for k := range req.Headers {
			if strings.EqualFold(k, "Cookie") {
				hasCookie = true
			}
		}
		if !hasCookie {
			req.Headers["Cookie"] = t.cookie
		}
	}
	if len(req.Body) > 0 {
		body = bytes.NewReader(req.Body)
	}
	method := req.Method
	if method == "" {
		method = http.MethodGet
	}
	httpReq, err := http.NewRequestWithContext(ctx, method, req.URL, body)
	if err != nil {
		return nil, err
	}
	for k, v := range req.Headers {
		httpReq.Header.Set(k, v)
	}
	resp, err := t.client.Do(httpReq)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	rawBody, err := io.ReadAll(io.LimitReader(resp.Body, 8<<20))
	if err != nil {
		return nil, err
	}
	headers := make(map[string]string, len(resp.Header))
	for k, vals := range resp.Header {
		if strings.EqualFold(k, "Set-Cookie") || strings.EqualFold(k, "Cookie") {
			continue
		}
		if len(vals) > 0 {
			headers[k] = vals[0]
		}
	}
	cookies := make(map[string]string, len(resp.Cookies()))
	for _, c := range resp.Cookies() {
		if c.Name != "" {
			cookies[c.Name] = c.Value
		}
	}
	return &sdk.Response{
		StatusCode: resp.StatusCode,
		Headers:    headers,
		Body:       rawBody,
		Cookies:    cookies,
	}, nil
}

func (d *Downloader) openhgLazy() (*sdk.Client, error) {
	d.openhgMu.Lock()
	defer d.openhgMu.Unlock()
	if d.openhg.client != nil {
		return d.openhg.client, nil
	}
	profile := filepath.Join(d.cfg.dataDir, "openhg-profile.json")
	opts := sdk.Options{}
	if d.client != nil {
		opts.Transport = openhgHTTPTransport{client: d.client, cookie: d.hongguoLoginCookie()}
	}
	if signerURL, signerToken := d.openhgSignerConfig(); signerURL != "" {
		opts.SignerURL = signerURL
		opts.SignerToken = signerToken
	}
	client, err := adapters.NewClient(profile, opts)
	if err != nil {
		return nil, err
	}
	d.openhg.client = client
	return client, nil
}

func (d *Downloader) fetchHongguoCategories(ctx context.Context) ([]nativeCategory, error) {
	client, err := d.openhgLazy()
	if err != nil {
		return nil, err
	}
	rows, err := client.ShortFilterPanel(ctx, "")
	if err != nil {
		return nil, err
	}
	var categories []nativeCategory
	for _, row := range rows {
		if row.Key != "genre" {
			continue
		}
		for _, option := range row.Options {
			id := strings.TrimSpace(option.Value)
			name := strings.TrimSpace(option.Name)
			if id == "" || name == "" || id == "all" {
				continue
			}
			categories = append(categories, nativeCategory{ID: id, Name: name})
		}
	}
	if len(categories) == 0 {
		return nil, errors.New("红果来源未返回有效分類")
	}
	return categories, nil
}

func (d *Downloader) resolveHongguoOpenHGMedia(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果視頻 ID 無效")
	}
	client, err := d.openhgLazy()
	if err != nil {
		return providerMedia{}, err
	}
	var pb *model.Playback
	var resolveErr error
	for attempt := 0; attempt < 3; attempt++ {
		pb, resolveErr = client.ResolvePlayback(ctx, videoID, sdk.PlaybackOptions{})
		if resolveErr == nil || errors.Is(resolveErr, sdk.ErrDRMProtected) {
			break
		}
		if attempt < 2 {
			if resetErr := client.ResetDevice(ctx); resetErr == nil {
				time.Sleep(300 * time.Millisecond)
			}
		}
	}
	if pb == nil {
		if resolveErr == nil {
			return providerMedia{}, errors.New("红果 V5 未返回播放信息")
		}
		return providerMedia{}, resolveErr
	}
	media := providerMedia{Referer: "https://novel.snssdk.com/", Duration: time.Duration(pb.DurationSeconds) * time.Second}
	if pb.Protected {
		key, kerr := sdk.ContentKey(pb)
		var decoded []byte
		if kerr == nil {
			raw, herr := hex.DecodeString(key.Hex)
			if herr == nil && len(raw) == 16 {
				decoded = raw
			}
		}
		if len(decoded) == 0 {
			fallback, ferr := hongguoContentKey(pb.KeyMaterial)
			if ferr == nil && len(fallback) == 16 {
				decoded = fallback
			}
		}
		if len(decoded) == 16 {
			media.CENCKey = decoded
		} else if kerr != nil {
			return providerMedia{}, fmt.Errorf("红果 V5 密钥还原失敗: %w", kerr)
		}
	}
	best, serr := pb.Select("best")
	if serr != nil {
		return providerMedia{}, fmt.Errorf("红果 V5 無可播放碼流: %w", serr)
	}
	media.URL = best.URL
	media.Quality = best.Height
	for _, s := range pb.Streams {
		if strings.TrimSpace(s.URL) == "" {
			continue
		}
		v := media
		v.URL, v.Quality, v.Variants = s.URL, s.Height, nil
		media.Variants = append(media.Variants, v)
	}
	if len(media.Variants) == 0 {
		return providerMedia{}, errors.New("红果 V5 未返回可用碼流")
	}
	return media, nil
}

func (downloader *Downloader) hongguoSDKDetail(ctx context.Context, seriesID string) (hongguoDetailEntry, error) {
	if !hongguoNumericID.MatchString(seriesID) {
		return hongguoDetailEntry{}, errors.New("红果劇集 ID 無效")
	}
	client, err := downloader.openhgLazy()
	if err != nil {
		return hongguoDetailEntry{}, err
	}
	series, err := client.GetSeries(ctx, seriesID)
	if err != nil {
		return hongguoDetailEntry{}, err
	}
	if series == nil || series.ID != seriesID {
		return hongguoDetailEntry{}, errors.New("红果 SDK 未返回所請求的劇集")
	}
	page, err := client.ListEpisodes(ctx, seriesID, sdk.EpisodeOptions{})
	if err != nil {
		return hongguoDetailEntry{}, err
	}
	detail := map[string]any{
		"series_id":          series.ID,
		"series_title":       series.Title,
		"series_cover":       series.CoverURL,
		"series_intro":       series.Description,
		"episode_cnt":        strconv.Itoa(series.EpisodeCount),
		"episode_right_text": series.RightText,
		"category_name":      series.Category,
	}
	if series.Status == model.SeriesEnd {
		detail["series_status"] = "1"
	} else {
		detail["series_status"] = "0"
	}
	if series.PlayCount != 0 {
		detail["series_play_cnt"] = strconv.FormatInt(series.PlayCount, 10)
	}
	if series.Heat != 0 {
		detail["heat"] = strconv.FormatInt(series.Heat, 10)
	}
	entry := hongguoDetailEntry{Drama: hongguoDramaFromAny(detail, "短劇")}
	seen := make(map[string]bool, len(page.Items))
	numbers := make(map[int]bool, len(page.Items))
	for _, ep := range page.Items {
		if ep.Number < 1 || !hongguoNumericID.MatchString(ep.ID) {
			return entry, errors.New("红果 SDK 分集編號或視頻 ID 無效")
		}
		if seen[ep.ID] || numbers[ep.Number] {
			return entry, errors.New("红果 SDK 返回了重復分集")
		}
		seen[ep.ID], numbers[ep.Number] = true, true
		entry.Chapters = append(entry.Chapters, Chapter{
			ID:             providerChapterID(sourceHongguo, series.ID, ep.ID),
			Source:         sourceHongguo,
			Title:          fmt.Sprintf("第%d集", ep.Number),
			VideoURL:       "hongguo-cenc://" + ep.ID,
			CurrentEpisode: rawEpisode(ep.Number),
		})
	}
	if len(entry.Chapters) == 0 {
		return entry, errors.New("红果 App 未返回完整分集")
	}
	sort.Slice(entry.Chapters, func(left, right int) bool {
		leftIndex, _ := strconv.Atoi(entry.Chapters[left].EpisodeString(left + 1))
		rightIndex, _ := strconv.Atoi(entry.Chapters[right].EpisodeString(right + 1))
		return leftIndex < rightIndex
	})
	if err := validateHongguoEpisodeList(entry.Chapters, series.EpisodeCount); err != nil {
		return entry, err
	}
	return entry, nil
}
