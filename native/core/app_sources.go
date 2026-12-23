package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"
)

type nativeSourceTask struct {
	cancel context.CancelFunc
}

type nativeSourceRecord struct {
	Operation       string                       `json:"operation"`
	Running         bool                         `json:"running"`
	Stage           string                       `json:"stage"`
	Completed       int                          `json:"completed"`
	Total           int                          `json:"total"`
	Added           int                          `json:"added"`
	Error           string                       `json:"error,omitempty"`
	NeedsSave       bool                         `json:"needsSave,omitempty"`
	StartedAt       time.Time                    `json:"startedAt"`
	FinishedAt      time.Time                    `json:"finishedAt"`
	RetryAt         time.Time                    `json:"retryAt"`
	Health          *nativeSourceHealth          `json:"health,omitempty"`
	MetadataChecked map[string]time.Time         `json:"metadataChecked,omitempty"`
	MetadataRetryAt map[string]time.Time         `json:"metadataRetryAt,omitempty"`
	MetadataCursor  string                       `json:"metadataCursor,omitempty"`
	Routes          map[string]nativeRouteWindow `json:"routes,omitempty"`
}

type nativeSourceStatus struct {
	UnknownVIP       int                 `json:"unknownVip"`
	Source           string              `json:"source"`
	Count            int                 `json:"count"`
	Page             int                 `json:"page"`
	HasMore          bool                `json:"hasMore"`
	UpdatedAt        time.Time           `json:"updatedAt"`
	Operation        string              `json:"operation"`
	Running          bool                `json:"running"`
	Stage            string              `json:"stage"`
	Completed        int                 `json:"completed"`
	Total            int                 `json:"total"`
	Added            int                 `json:"added"`
	Error            string              `json:"error,omitempty"`
	StorageError     string              `json:"storageError,omitempty"`
	StartedAt        time.Time           `json:"startedAt"`
	FinishedAt       time.Time           `json:"finishedAt"`
	RetryAt          time.Time           `json:"retryAt"`
	Health           *nativeSourceHealth `json:"health,omitempty"`
	RouteSamples     int                 `json:"routeSamples"`
	RouteSuccessRate float64             `json:"routeSuccessRate"`
	RouteLatencyMS   int64               `json:"routeLatencyMs"`
}

func (engine *nativeEngine) lockSourceCatalog(ctx context.Context, source string) (func(), error) {
	engine.sourceCatalogMu.Lock()
	if engine.sourceCatalogs == nil {
		engine.sourceCatalogs = map[string]chan struct{}{}
	}
	gate := engine.sourceCatalogs[source]
	if gate == nil {
		gate = make(chan struct{}, 1)
		engine.sourceCatalogs[source] = gate
	}
	engine.sourceCatalogMu.Unlock()
	select {
	case gate <- struct{}{}:
		return func() { <-gate }, nil
	case <-ctx.Done():
		return nil, ctx.Err()
	}
}

func (engine *nativeEngine) loadSourceRecords() {
	engine.sourceRecords = map[string]nativeSourceRecord{}
	engine.sourceTasks = map[string]*nativeSourceTask{}
	path := filepath.Join(engine.directory, "sources.json")
	info, err := os.Stat(path)
	if err != nil || info.Size() > nativeSourceMaxBytes {
		return
	}
	body, err := os.ReadFile(path)
	var records map[string]nativeSourceRecord
	if err != nil || json.Unmarshal(body, &records) != nil {
		return
	}
	for source, record := range records {
		if !isHuangguoProviderSource(source) {
			continue
		}
		if record.Running {
			record.Running = false
			record.Stage = "任务已中断"
			record.Error = "上次任务未完成，已保留已更新内容，可重新开始"
		}
		if record.NeedsSave {
			record.NeedsSave = false
			record.Stage = "上次保存未完成"
			record.Error = "已恢复可读取的缓存，请重新更新"
			for key, state := range engine.catalogStates {
				if key == source || strings.HasPrefix(key, source+"|") {
					state.UpdatedAt = time.Time{}
					engine.catalogStates[key] = state
				}
			}
		}
		engine.sourceRecords[source] = record
	}
}

func (engine *nativeEngine) saveSourceRecordsLocked() error {
	body, err := json.Marshal(engine.sourceRecords)
	if err == nil && len(body) > nativeSourceMaxBytes {
		err = errNativeSourceLimit
	}
	if err == nil {
		err = writeNativeCacheFile(filepath.Join(engine.directory, "sources.json"), body)
	}
	engine.sourceSaveError = nativeSaveError("站源任务记录", err)
	return engine.sourceSaveError
}

func (engine *nativeEngine) sourceStatus(source string) nativeSourceStatus {
	source = canonicalProviderSource(source)
	done := make(chan nativeSourceStatus, 1)
	go func() {
		engine.mu.Lock()
		defer engine.mu.Unlock()
		status := engine.sourceStatusLocked(source)
		engine.cacheSourceStatusLocked(source, status)
		done <- status
	}()
	select {
	case status := <-done:
		return status
	case <-time.After(12 * time.Second):
		engine.sourceStatusMu.Lock()
		cached, ok := engine.sourceStatusCache[source]
		engine.sourceStatusMu.Unlock()
		if ok {
			return cached
		}
		return nativeSourceStatus{Source: source}
	}
}

func (engine *nativeEngine) cacheSourceStatusLocked(source string, status nativeSourceStatus) {
	if engine.sourceStatusCache == nil {
		engine.sourceStatusCache = map[string]nativeSourceStatus{}
	}
	engine.sourceStatusCache[source] = status
}

func (engine *nativeEngine) sourceStatusLocked(source string) nativeSourceStatus {
	record := engine.sourceRecords[source]
	state, found := engine.catalogStates[source]
	warning := engine.storageWarningLocked()
	stage := record.Stage
	unknownVIP := 0
	if source == sourceHuangdou {
		for _, drama := range engine.catalogs[source] {
			if drama.VIP == nil {
				unknownVIP++
			}
		}
	}
	if warning != "" && !record.Running && stage == "已完成" {
		stage = "等待保存"
	}
	routeSamples, routeSuccesses := 0, 0
	var routeLatency int64
	for _, window := range record.Routes {
		telemetry := window.telemetry()
		routeSamples += telemetry.Samples
		routeSuccesses += telemetry.Successes
		routeLatency += telemetry.LatencyMS * int64(telemetry.Samples)
	}
	routeSuccessRate := 0.0
	if routeSamples > 0 {
		routeSuccessRate = float64(routeSuccesses) / float64(routeSamples)
	}
	routeLatencyMS := int64(0)
	if routeSamples > 0 {
		routeLatencyMS = routeLatency / int64(routeSamples)
	}
	return nativeSourceStatus{Source: source, Count: len(engine.catalogs[source]), UnknownVIP: unknownVIP, Page: max(1, state.Page), HasMore: !found || state.HasMore,
		UpdatedAt: state.UpdatedAt, Operation: record.Operation, Running: record.Running, Stage: stage,
		Completed: record.Completed, Total: record.Total, Added: record.Added, Error: record.Error,
		StorageError: warning,
		StartedAt:    record.StartedAt, FinishedAt: record.FinishedAt, RetryAt: record.RetryAt, Health: record.Health,
		RouteSamples: routeSamples, RouteSuccessRate: routeSuccessRate, RouteLatencyMS: routeLatencyMS}
}

func (engine *nativeEngine) changeSourceRecord(source string, change func(*nativeSourceRecord)) {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	if engine.sourceRecords == nil {
		engine.sourceRecords = map[string]nativeSourceRecord{}
	}
	record := engine.sourceRecords[source]
	change(&record)
	engine.sourceRecords[source] = record
	engine.cacheSourceStatusLocked(source, engine.sourceStatusLocked(source))
	engine.saveSourceRecordsLocked()
}

func (engine *nativeEngine) observeNativeRoute(source string, ok bool, milliseconds int64, quality int) {
	if source == "" {
		return
	}
	key := "all"
	if ok && quality > 0 {
		key = strconv.Itoa(quality)
	}
	engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
		if record.Routes == nil {
			record.Routes = map[string]nativeRouteWindow{}
		}
		window := record.Routes[key]
		window.observe(ok, milliseconds)
		record.Routes[key] = window
	})
}

func (engine *nativeEngine) nativeRouteWindows(dramaID string) map[string]nativeRouteWindow {
	source := canonicalProviderSource(sourceFromDramaID(dramaID))
	if source == "" {
		return nil
	}
	engine.mu.Lock()
	defer engine.mu.Unlock()
	return engine.sourceRecords[source].Routes
}

func (engine *nativeEngine) startSourceTask(source, operation string, drama nativeDrama) (nativeSourceStatus, error) {
	source = canonicalProviderSource(source)
	if !nativeSourceAvailable(source) {
		return nativeSourceStatus{}, errNativeBuildSource
	}
	switch operation {
	case "recheck", "update", "more", "metadata", "vipMetadata", "check", "checkCatalog", "retrySave":
	default:
		return nativeSourceStatus{}, errors.New("无效的站源操作")
	}
	if operation == "vipMetadata" && source != sourceHuangdou {
		return nativeSourceStatus{}, errors.New("当前站源不需要补齐 VIP 资料")
	}
	if drama.ID != "" && (!nativeDramaAvailable(drama) || sourceFromDramaID(drama.ID) != source) {
		return nativeSourceStatus{}, errNativeBuildSource
	}
	if operation == "retrySave" {
		return engine.retrySourceSave(source), nil
	}
	engine.mu.Lock()
	if engine.sourceTasks == nil {
		engine.sourceTasks = map[string]*nativeSourceTask{}
	}
	if task := engine.sourceTasks[source]; task != nil {
		status := engine.sourceStatusLocked(source)
		engine.mu.Unlock()
		return status, nil
	}
	if engine.sourceRecords == nil {
		engine.sourceRecords = map[string]nativeSourceRecord{}
	}
	previous := engine.sourceRecords[source]
	if operation == "recheck" && (source != sourceHuangguoVideo || previous.RetryAt.IsZero() || previous.Operation == "recheck") {
		engine.mu.Unlock()
		return nativeSourceStatus{}, errors.New("無待重測項目")
	}
	if time.Now().Before(previous.RetryAt) {
		engine.mu.Unlock()
		return nativeSourceStatus{}, fmt.Errorf("站源暂时暂停请求，请在 %d 秒后重试", max(1, int(time.Until(previous.RetryAt).Seconds()+.999)))
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Minute)
	task := &nativeSourceTask{cancel: cancel}
	engine.sourceTasks[source] = task
	previous.Operation, previous.Running, previous.Stage = operation, true, "准备中"
	previous.Completed, previous.Total, previous.Added = 0, 0, 0
	previous.NeedsSave = false
	previous.Error, previous.StartedAt, previous.FinishedAt, previous.RetryAt = "", time.Now(), time.Time{}, time.Time{}
	engine.sourceRecords[source] = previous
	engine.saveSourceRecordsLocked()
	status := engine.sourceStatusLocked(source)
	engine.cacheSourceStatusLocked(source, status)
	engine.mu.Unlock()
	go engine.runSourceTask(ctx, source, operation, drama, task)
	return status, nil
}

func (engine *nativeEngine) cancelSourceTask(source string) nativeSourceStatus {
	source = canonicalProviderSource(source)
	engine.mu.Lock()
	defer engine.mu.Unlock()
	if task := engine.sourceTasks[source]; task != nil {
		task.cancel()
		record := engine.sourceRecords[source]
		record.Stage = "正在停止"
		engine.sourceRecords[source] = record
	}
	status := engine.sourceStatusLocked(source)
	engine.cacheSourceStatusLocked(source, status)
	return status
}

func (engine *nativeEngine) runSourceTask(ctx context.Context, source, operation string, drama nativeDrama, task *nativeSourceTask) {
	var err error
	defer func() {
		if recover() != nil {
			err = errors.New("站源任务处理失败，已保留缓存")
		}
		task.cancel()
		engine.mu.Lock()
		defer engine.mu.Unlock()
		delete(engine.sourceTasks, source)
		record := engine.sourceRecords[source]
		record.Running, record.FinishedAt = false, time.Now()
		record.Stage = "已完成"
		if err != nil {
			record.Stage, record.Error = "未完成", publicError(err).Error()
			var persistence *nativePersistenceError
			if errors.As(err, &persistence) {
				record.NeedsSave, record.Error = engine.catalogSaveError != nil, ""
				record.Stage = "已保存，可继续更新"
				if record.NeedsSave {
					record.Stage = "等待保存"
				}
			}
			if errors.Is(err, context.Canceled) {
				record.Stage, record.Error = "已停止", "已保留更新内容，可稍后继续"
			}
			if errors.Is(err, context.DeadlineExceeded) {
				record.Error = "本次站源任务超时，已保留更新内容，可继续更新"
			}
			var backoff *requestBackoff
			if errors.As(err, &backoff) {
				record.RetryAt = backoff.until
			}
		}
		engine.sourceRecords[source] = record
		engine.cacheSourceStatusLocked(source, engine.sourceStatusLocked(source))
		engine.saveSourceRecordsLocked()
	}()
	if operation == "check" || operation == "checkCatalog" || operation == "recheck" {
		err = engine.checkSource(ctx, source, drama, operation != "checkCatalog")
	} else {
		ctx = context.WithValue(ctx, backgroundCatalogKey{}, true)
		err = engine.updateSource(ctx, source, operation)
	}
}

func (engine *nativeEngine) updateSource(ctx context.Context, source, operation string) error {
	before := engine.nativeCached(source)
	count := len(before.Items)
	defer func() {
		after := len(engine.nativeCached(source).Items)
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Added = max(0, after-count) })
	}()
	if operation == "update" {
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Stage = "查找新剧" })
		page, err := engine.nativeCatalog(ctx, nativeInput{Source: source, Page: 1, Force: true})
		if err != nil {
			return err
		}
		if page.Warning != "" {
			if page.saveError != nil {
				return page.saveError
			}
			return errors.New(page.Warning)
		}
	}
	if operation == "more" || operation == "update" && before.HasMore && len(before.Items) > 0 {
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) { record.Stage = "继续加载历史分页" })
		current := engine.nativeCached(source)
		if current.HasMore {
			next := current.Page + 1
			if len(current.Items) == 0 {
				next = 1
			}
			page, err := engine.nativeCatalog(ctx, nativeInput{Source: source, Page: next, Force: true})
			if err != nil {
				return err
			}
			if page.Warning != "" {
				if page.saveError != nil {
					return page.saveError
				}
				return errors.New(page.Warning)
			}
		}
	}
	if operation == "more" {
		return nil
	}
	items := engine.nativeCached(source).Items
	var pending []nativeDrama
	engine.mu.Lock()
	record := engine.sourceRecords[source]
	start := 0
	for index, drama := range items {
		if drama.ID == record.MetadataCursor {
			start = index + 1
			break
		}
	}
	for scanned := 0; scanned < len(items); scanned++ {
		drama := items[(start+scanned)%len(items)]
		if len(pending) >= 8 {
			break
		}
		if operation == "vipMetadata" && drama.VIP != nil {
			continue
		}
		if operation != "vipMetadata" && time.Since(record.MetadataChecked[drama.ID]) < 24*time.Hour {
			continue
		}
		if time.Now().Before(record.MetadataRetryAt[drama.ID]) {
			continue
		}
		if operation == "metadata" || operation == "vipMetadata" || drama.Episodes <= 0 || drama.Description == "" || source == sourceHuangdou && drama.VIP == nil {
			pending = append(pending, drama)
		}
	}
	engine.mu.Unlock()
	engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
		record.Stage, record.Completed, record.Total = "补齐剧集资料", 0, len(pending)
	})
	var failures []error
	for index, drama := range pending {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		result, err := engine.nativeDetail(ctx, drama)
		unknownVIP := false
		if err == nil {
			fresh := result.(map[string]any)["drama"].(nativeDrama)
			var metadataErr error
			if nativeNeedsExtraMetadata(fresh) {
				fresh, metadataErr = engine.nativeExtraMetadata(ctx, fresh)
			}
			unknownVIP = source == sourceHuangdou && fresh.VIP == nil
			engine.mu.Lock()
			engine.catalogs[source] = mergeNativeCatalog(engine.catalogs[source], []nativeDrama{fresh})
			for key, items := range engine.catalogs {
				if !strings.HasPrefix(key, source+"|") {
					continue
				}
				for index := range items {
					if items[index].ID == fresh.ID {
						items[index] = mergeNativeDrama(items[index], fresh)
					}
				}
			}
			err = engine.writeCatalogDiskLocked()
			engine.mu.Unlock()
			if err == nil {
				err = metadataErr
			}
		}
		engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
			record.Completed = index + 1
			record.MetadataCursor = drama.ID
			if err == nil {
				if record.MetadataChecked == nil {
					record.MetadataChecked = map[string]time.Time{}
				}
				record.MetadataChecked[drama.ID] = time.Now()
				delete(record.MetadataRetryAt, drama.ID)
				if unknownVIP {
					if record.MetadataRetryAt == nil {
						record.MetadataRetryAt = map[string]time.Time{}
					}
					record.MetadataRetryAt[drama.ID] = time.Now().Add(5 * time.Minute)
				}
			} else if ctx.Err() == nil {
				if record.MetadataRetryAt == nil {
					record.MetadataRetryAt = map[string]time.Time{}
				}
				retry := 5 * time.Minute
				if strings.Contains(err.Error(), "404") {
					retry = 24 * time.Hour
				}
				record.MetadataRetryAt[drama.ID] = time.Now().Add(retry)
			}
		})
		if err != nil {
			var persistence *nativePersistenceError
			if errors.As(err, &persistence) {
				return err
			}
			failures = append(failures, err)
			var backoff *requestBackoff
			if errors.As(err, &backoff) || len(failures) >= 2 {
				break
			}
		}
	}
	return errors.Join(failures...)
}
