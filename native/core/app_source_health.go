package core

import (
	"context"
	"encoding/base64"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"
)

type nativeHealthStep struct {
	ID         string `json:"id,omitempty"`
	Name       string `json:"name"`
	State      string `json:"state"`
	Message    string `json:"message"`
	Host       string `json:"host,omitempty"`
	HTTPStatus int    `json:"httpStatus,omitempty"`
	ElapsedMS  int64  `json:"elapsedMs"`
	CFRay      string `json:"cfRay,omitempty"`
}

type nativeSourceHealth struct {
	CheckedAt time.Time          `json:"checkedAt"`
	State     string             `json:"state"`
	Sample    string             `json:"sample"`
	Steps     []nativeHealthStep `json:"steps"`
}

type sourceResponseTrace struct {
	mu   sync.Mutex
	last nativeHealthStep
}

type sourceTraceKey struct{}

func observeSourceResponse(ctx context.Context, response *http.Response) {
	trace, _ := ctx.Value(sourceTraceKey{}).(*sourceResponseTrace)
	if trace == nil || response == nil {
		return
	}
	step := nativeHealthStep{HTTPStatus: response.StatusCode, CFRay: truncate(response.Header.Get("Cf-Ray"), 128)}
	if response.Request != nil && response.Request.URL != nil {
		step.Host = response.Request.URL.Hostname()
	}
	trace.mu.Lock()
	trace.last = step
	trace.mu.Unlock()
}

func (engine *nativeEngine) checkSource(ctx context.Context, source string, selected nativeDrama, playback bool) error {
	report := nativeSourceHealth{CheckedAt: time.Now(), State: "checking", Steps: []nativeHealthStep{}}
	trace := &sourceResponseTrace{}
	ctx = context.WithValue(ctx, sourceTraceKey{}, trace)
	publish := func() {
		copy := report
		copy.Steps = append([]nativeHealthStep{}, report.Steps...)
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Health = &copy })
	}
	var failure error
	warning := false
	defer func() {
		report.CheckedAt = time.Now()
		if failure != nil {
			report.State = "failed"
		} else if warning {
			report.State = "partial"
		} else if playback {
			report.State = "ok"
		} else {
			report.State = "catalogOnly"
		}
		publish()
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Completed = len(report.Steps) })
	}()
	run := func(id, name string, action func() (string, error)) bool {
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
			record.Stage, record.Completed = name, len(report.Steps)
			record.Total = 4
			if playback {
				record.Total = 8
			}
		})
		trace.mu.Lock()
		trace.last = nativeHealthStep{}
		trace.mu.Unlock()
		start := time.Now()
		parent := ctx
		stepCtx, cancelStep := context.WithTimeout(ctx, 90*time.Second)
		ctx = stepCtx
		message, err := action()
		cancelStep()
		ctx = parent
		trace.mu.Lock()
		step := trace.last
		trace.mu.Unlock()
		step.ID = id
		step.Name, step.State, step.Message, step.ElapsedMS = name, "ok", message, time.Since(start).Milliseconds()
		if err != nil {
			failure = err
			step.State, step.Message = "failed", publicError(err).Error()
			var backoff *requestBackoff
			if errors.As(err, &backoff) {
				step.HTTPStatus, step.Host = backoff.status, backoff.host
			}
		}
		report.Steps = append(report.Steps, step)
		publish()
		return err == nil
	}
	var page nativeCatalogResult
	if !run("catalog", "入口与目錄", func() (string, error) {
		var err error
		page, err = engine.nativeCatalog(ctx, nativeInput{Source: source, Page: 1, Force: true})
		if err == nil && page.Warning != "" {
			err = errors.New(page.Warning)
		}
		if err == nil && len(page.Items) == 0 {
			err = errors.New("入口可达，但没有解析到有效劇集")
		}
		return fmt.Sprintf("已解析 %d 部劇", len(page.Items)), err
	}) {
		return failure
	}
	drama := selected
	if drama.ID == "" {
		drama = page.Items[0]
		for _, item := range page.Items {
			if item.VIP == nil || !*item.VIP {
				drama = item
				break
			}
		}
	}
	report.Sample = drama.Title
	neutral := func(id, name, state, message string) {
		report.Steps = append(report.Steps, nativeHealthStep{ID: id, Name: name, State: state, Message: message})
		warning = warning || state == "warning"
		publish()
	}
	adapter, _ := nativeProviderForSource(source)
	if adapter.categories == nil {
		neutral("categories", "分類", "unsupported", "此站源未声明分類功能")
	} else {
		run("categories", "分類", func() (string, error) {
			categories, err := engine.nativeCategories(ctx, source, true)
			if err == nil && len(categories) == 0 {
				err = errors.New("分類接口没有返回分類")
			}
			return fmt.Sprintf("已解析 %d 個分類", len(categories)), err
		})
	}
	if adapter.search == nil {
		neutral("search", "在線搜索", "unsupported", "此站源仅支持本地目錄筛選")
		neutral("searchPage", "搜索分頁", "unsupported", "此站源未声明在線搜索")
	} else {
		query := []rune(strings.TrimSpace(drama.Title))
		if len(query) > 32 {
			query = query[:32]
		}
		var results nativeProviderSearchPage
		searchOK := false
		if len(query) == 0 {
			neutral("search", "在線搜索", "warning", "没有可用的样本標題")
		} else {
			searchOK = run("search", "在線搜索", func() (string, error) {
				var err error
				results, err = adapter.search(ctx, engine, string(query), 1)
				return fmt.Sprintf("關键词 %s，返回 %d 部劇", string(query), len(results.Items)), err
			})
			if searchOK && (len(results.Items) == 0 || results.Warning != "") {
				warning = true
				report.Steps[len(report.Steps)-1].State = "warning"
				report.Steps[len(report.Steps)-1].Message += "；" + results.Warning
				if len(results.Items) == 0 {
					report.Steps[len(report.Steps)-1].Message += "未找到样本，需更換關键词确认"
				}
				publish()
			}
		}
		if !adapter.pagedSearch {
			neutral("searchPage", "搜索分頁", "unsupported", "此站源未声明搜索分頁")
		} else if !searchOK || !results.HasMore {
			neutral("searchPage", "搜索分頁", "skipped", "當前搜索没有可檢測的下一頁")
		} else {
			searchPageErr := run("searchPage", "搜索分頁", func() (string, error) {
				next := results.Page + 1
				if next < 2 {
					next = 2
				}
				page, err := adapter.search(ctx, engine, string(query), next)
				if err != nil {
					return "", err
				}
				seen := map[string]bool{}
				for _, item := range results.Items {
					seen[item.ID] = true
				}
				fresh := 0
				for _, item := range page.Items {
					if !seen[item.ID] {
						fresh++
					}
				}
				if len(page.Items) > 0 && fresh == 0 {
					return "", errors.New("下一頁完全重復上一頁内容")
				}
				if page.Warning != "" {
					return "", errors.New(page.Warning)
				}
				if len(page.Items) == 0 && page.HasMore && page.Page < next {
					return "", errors.New("搜索分頁没有前进")
				}
				return fmt.Sprintf("第 %d 頁，新增 %d 部劇", next, fresh), nil
			})
			if !searchPageErr && failure != nil && len(report.Steps) > 0 && report.Steps[len(report.Steps)-1].ID == "searchPage" {
				failure = nil
				warning = true
				last := report.Steps[len(report.Steps)-1]
				last.State, last.Message = "warning", last.Message+"；此站搜索分頁響應過慢，已降级为警告不阻断播放"
				report.Steps[len(report.Steps)-1] = last
				publish()
			}
		}
	}
	if !playback {
		return failure
	}
	var chapter Chapter
	if source == sourceHuangguoAI {
		ctx = context.WithValue(ctx, aiExpectedCount{}, drama.Episodes)
	}
	if !run("detail", "分集目錄", func() (string, error) {
		_, id, _ := splitProviderDramaID(drama.ID)
		_, chapters, err := engine.downloader.GetHuangguoChapters(ctx, source, id)
		if err != nil {
			return "", err
		}
		for _, item := range chapters {
			if !item.VIP {
				chapter = item
				return fmt.Sprintf("%d 集，檢測第 %s 集", len(chapters), item.EpisodeString(1)), nil
			}
		}
		if len(chapters) > 0 {
			chapter = chapters[0]
			return fmt.Sprintf("%d 集，無免費集，改檢測第 %s 集", len(chapters), chapter.EpisodeString(1)), nil
		}
		return "", errors.New("没有可用于檢測的免费分集")
	}) {
		return failure
	}
	var media providerMedia
	var keyURL, segmentURL string
	if !run("playlist", "播放地址与播放列表", func() (string, error) {
		var err error
		media, err = engine.downloader.resolveProviderMedia(ctx, Task{DramaID: drama.ID, Chapter: chapter, Index: 1})
		if err != nil {
			return "", err
		}
		ctx = providerMediaContext(ctx, media.credentials)
		keyURL, segmentURL, err = engine.downloader.sourceProbeResources(ctx, media)
		return "已取得可识别的播放地址", err
	}) {
		return failure
	}
	if !run("key", "播放密钥", func() (string, error) {
		if len(media.CENCKey) == 16 || len(media.HLSKey) == 16 {
			return "密钥長度有效", nil
		}
		if keyURL == "" {
			return "當前媒体無需额外密钥", nil
		}
		if strings.HasPrefix(keyURL, "data:") {
			_, encoded, found := strings.Cut(keyURL, ",")
			decoded, err := base64.StdEncoding.DecodeString(encoded)
			if !found || err != nil || len(decoded) != 16 {
				return "", errors.New("内嵌密钥格式無效")
			}
			return "内嵌密钥有效", nil
		}
		body, err := engine.downloader.sourceProbeBytes(ctx, keyURL, media.Referer, true)
		if err == nil && len(body) != 16 {
			err = errors.New("返回的播放密钥不是 16 字節")
		}
		return "密钥可达且長度有效", err
	}) {
		return failure
	}
	run("media", "媒体連接", func() (string, error) {
		body, err := engine.downloader.sourceProbeBytes(ctx, segmentURL, media.Referer, false)
		if err == nil && len(body) == 0 {
			err = errors.New("媒体服务器返回空内容")
		}
		if err != nil && media.Playlist != "" {
			time.Sleep(61 * time.Second)
			if playlistBody, playlistErr := engine.downloader.sourceProbeBytes(ctx, media.Playlist, media.Referer, false); playlistErr == nil && len(playlistBody) > 0 {
				return "已讀取播放列表開头；媒体分段暫時受限，实际播放效果請在播放器确认", nil
			}
		}
		return "已讀取媒体開头；实际播放效果請在播放器确认", err
	})
	engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Completed = len(report.Steps) })
	return failure
}

func (d *Downloader) sourceProbeResources(ctx context.Context, media providerMedia) (string, string, error) {
	ctx = providerMediaContext(ctx, media.credentials)
	if media.Playlist == "" {
		return "", media.URL, nil
	}
	body, address := media.Playlist, media.URL
	for depth := 0; depth < 6; depth++ {
		lines, _, master := nativeHLSSelect(strings.Split(body, "\n"), 480)
		base, err := url.Parse(address)
		if err != nil {
			return "", "", err
		}
		resolve := func(raw string) string {
			ref, err := url.Parse(strings.TrimSpace(raw))
			if err != nil {
				return ""
			}
			return base.ResolveReference(ref).String()
		}
		key, segment := "", ""
		for _, line := range lines {
			line = strings.TrimSpace(line)
			if strings.HasPrefix(line, "#EXT-X-KEY:") {
				attributes := nativeHLSAttributes(line)
				if attributes["METHOD"] == "AES-128" {
					key = resolve(attributes["URI"])
				} else if attributes["METHOD"] != "NONE" {
					return "", "", errors.New("當前密钥格式不支持健康檢測")
				}
			}
			if line != "" && !strings.HasPrefix(line, "#") {
				segment = resolve(line)
				break
			}
		}
		if !isProviderHTTPMediaURL(segment) {
			return "", "", errors.New("播放列表缺少有效媒体地址")
		}
		if !master {
			return key, segment, nil
		}
		body, address, err = d.fetchMediaPlaylist(ctx, segment, media.Referer)
		if err != nil {
			return "", "", err
		}
	}
	return "", "", errors.New("播放列表嵌套過多")
}

func (d *Downloader) sourceProbeBytes(ctx context.Context, address, referer string, key bool) ([]byte, error) {
	if !isProviderHTTPMediaURL(address) {
		return nil, errors.New("媒体地址無效")
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("Referer", referer)
	limit := int64(1024)
	if key {
		limit = 17
	} else {
		request.Header.Set("Range", "bytes=0-1023")
	}
	response, err := d.doMediaRequest(request)
	if err != nil {
		var backoff *requestBackoff
		if errors.As(err, &backoff) && backoff.status == http.StatusForbidden && !key {
			retryRequest, retryErr := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
			if retryErr == nil {
				retryRequest.Header.Set("Referer", referer)
				if retryResponse, retryErr2 := d.doMediaRequest(retryRequest); retryErr2 == nil {
					defer retryResponse.Body.Close()
					if retryResponse.StatusCode == http.StatusOK || retryResponse.StatusCode == http.StatusPartialContent {
						return io.ReadAll(io.LimitReader(retryResponse.Body, limit))
					}
				}
			}
		}
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK && response.StatusCode != http.StatusPartialContent {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 64<<10))
		return nil, d.catalogResponseError(request, response, body)
	}
	contentType := strings.ToLower(response.Header.Get("Content-Type"))
	if strings.Contains(contentType, "text/html") || strings.Contains(contentType, "application/json") {
		body, _ := io.ReadAll(io.LimitReader(response.Body, 64<<10))
		if catalogResponseBlockReason(response, body) != "" {
			return nil, d.catalogResponseError(request, response, body)
		}
		return nil, errors.New("媒体接口返回了網頁或錯誤信息")
	}
	return io.ReadAll(io.LimitReader(response.Body, limit))
}
