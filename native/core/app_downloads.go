package core

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"sync"
	"time"
)

var errNativeLocalFile = errors.New("本地文件缺失或不完整，請重新下載或選擇在線播放")

const nativeDownloadProgressCheckpoint = 5 * time.Second

type nativeDownloadEpisode struct {
	Chapter Chapter `json:"chapter"`
	Index   int     `json:"index"`
}

type nativeDownloadJob struct {
	LANPending         bool        `json:"lanPending,omitempty"`
	ProcessingStage    string      `json:"processingStage,omitempty"`
	ProcessingProgress float64     `json:"processingProgress,omitempty"`
	Layout             int         `json:"layout,omitempty"`
	StopReason         string      `json:"stopReason,omitempty"`
	ErrorCode          string      `json:"errorCode,omitempty"`
	RetryAt            int64       `json:"retryAt,omitempty"`
	RetryCount         int         `json:"retryCount,omitempty"`
	MimeType           string      `json:"mimeType,omitempty"`
	ID                 string      `json:"id"`
	Drama              nativeDrama `json:"drama"`
	Chapter            Chapter     `json:"chapter"`
	Index              int         `json:"index"`
	Quality            int         `json:"quality"`
	ActualQuality      int         `json:"actualQuality"`
	State              string      `json:"state"`
	Archived           bool        `json:"archived,omitempty"`
	Folder             string      `json:"folder,omitempty"`
	File               string      `json:"file,omitempty"`
	Bytes              int64       `json:"bytes"`
	Total              int64       `json:"total"`
	Progress           float64     `json:"progress"`
	Error              string      `json:"error,omitempty"`
	Created            int64       `json:"created"`
	Revision           int64       `json:"revision,omitempty"`
}

type nativeDownloadRecord struct {
	LANDigest        string  `json:"lanDigest,omitempty"`
	LANPeer          string  `json:"lanPeer,omitempty"`
	LANTransfer      bool    `json:"lanTransfer,omitempty"`
	RawReady         bool    `json:"rawReady,omitempty"`
	MP4Ready         bool    `json:"mp4Ready,omitempty"`
	MP4Token         string  `json:"mp4Token,omitempty"`
	ExpectedDuration float64 `json:"expectedDuration,omitempty"`
	nativeDownloadJob
	File string `json:"file,omitempty"`
	Key      string `json:"key,omitempty"`
	Rescanned bool   `json:"rescanned,omitempty"`
}

type nativeDownloadResult struct {
	mimeType string
	file     string
	key      string
	quality  int
}

type nativeDownloads struct {
	lanDescriptions map[string]*nativeLANDescription
	describeDigest  func(context.Context, string, func(int64, int64)) (int64, string, error)
	lanReceipts     map[string]bool
	finalizing      map[string]*nativeMP4Claim
	closeOnce       sync.Once
	quiescing       bool
	fileWorkers     sync.WaitGroup
	removals        map[string]bool
	persistence     *nativeDownloadPersistence
	policySnapshot  nativeDownloadPolicySnapshot
	policyWake      chan struct{}
	readers         map[string]string
	onlyUnmetered   bool
	onlyCharging    bool
	minFreeMiB      int
	environment     nativeDownloadEnvironment
	policyDirty     bool
	policyStop      chan struct{}
	policyStopOnce  sync.Once
	mu              sync.Mutex
	root            string
	engine          *nativeEngine
	jobs            map[string]*nativeDownloadRecord
	active          map[string]context.CancelFunc
	closed          bool
	moving          bool
	mediaBusy       bool
	loadErr         error
	indexRescue     *nativeDownloadIndexRescue
	workers         sync.WaitGroup
	lastSaved       time.Time
	concurrency     int
	bySource        bool
	resolve         func(context.Context, nativeDownloadJob) (providerMedia, error)
}

func nativeDownloadID(drama string, episode int, chapterIDs ...string) string {
	identity := strconv.Itoa(episode)
	if len(chapterIDs) > 0 && chapterIDs[0] != "" {
		identity = "chapter\x00" + chapterIDs[0]
	}
	hash := sha256.Sum256([]byte(drama + "\x00" + identity))
	return hex.EncodeToString(hash[:16])
}

func nativeDownloadVersion(job nativeDownloadJob) string {
	version := fmt.Sprintf("%d-%d-%d", job.Created, job.Bytes, job.ActualQuality)
	if job.Revision > 0 {
		version += "-" + strconv.FormatInt(job.Revision, 10)
	}
	return version
}

func (manager *nativeDownloads) unarchivedCountLocked() int {
	count := 0
	for _, job := range manager.jobs {
		if !job.Archived {
			count++
		}
	}
	return count
}

func newNativeDownloads(engine *nativeEngine) *nativeDownloads {
	manager := &nativeDownloads{root: nativeDownloadLocation(engine.directory), engine: engine,
		jobs: map[string]*nativeDownloadRecord{}, active: map[string]context.CancelFunc{}}
	settings := engine.resourceSettings()
	manager.concurrency, manager.bySource = settings.DownloadConcurrency, settings.DownloadBySource
	manager.onlyUnmetered, manager.onlyCharging, manager.minFreeMiB = settings.DownloadOnlyUnmetered, settings.DownloadOnlyCharging, settings.DownloadMinFreeMiB
	manager.policyStop = make(chan struct{})
	manager.policyWake = make(chan struct{}, 1)
	manager.resolve = func(ctx context.Context, job nativeDownloadJob) (providerMedia, error) {
		return engine.downloader.resolveProviderMedia(ctx, Task{
			DramaID: job.Drama.ID, DramaTitle: job.Drama.Title, Chapter: job.Chapter, Index: job.Index})
	}
	manager.loadErr = manager.load()
	if manager.loadErr == nil {
		go manager.watchDownloadPolicy()
	}
	return manager
}

func (manager *nativeDownloads) retryStorageAccess() error {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.loadErr == nil {
		return nil
	}
	if manager.closed || manager.moving || len(manager.active) > 0 || manager.persistence != nil {
		return manager.loadErr
	}
	previous, previousRescue := manager.jobs, manager.indexRescue
	manager.jobs = map[string]*nativeDownloadRecord{}
	manager.loadErr = nil
	if err := manager.load(); err != nil {
		manager.loadErr = err
		manager.jobs, manager.indexRescue = previous, previousRescue
		return err
	}
	go manager.watchDownloadPolicy()
	return nil
}

func (manager *nativeDownloads) load() error {
	if err := os.MkdirAll(manager.root, 0700); err != nil {
		return errors.New("無法創建下載目錄，請檢查存儲空間和權限")
	}
	manager.indexRescue = nil
	records, err := manager.readDownloadIndex()
	if err != nil {
		rescanned := manager.rescanDownloadRecords()
		if len(rescanned) == 0 {
			return err
		}
		manager.loadDownloadRecords(rescanned)
		return nil
	}
	for _, record := range records {
		record.Drama = migrateNativeDrama(record.Drama)
		if !nativeDownloadAvailable(record.nativeDownloadJob) {
			manager.jobs[record.ID] = record
			continue
		}
		switch record.State {
		case "removing":
			if err := manager.removeJobFiles(record.nativeDownloadJob); err != nil {
				return err
			}
			continue
		case "downloading", "queued":
			record.State = "paused"
			record.Error = "上次下載已暫停，點擊繼續"
			record.StopReason = "interrupted"
		case "waiting", "paused", "failed", "completed", "processing":
		default:
			continue
		}
		manager.jobs[record.ID] = record
	}
	if err := manager.migrateDownloadNames(); err != nil {
		return err
	}
	manager.markMissingDownloadFiles()
	return manager.recoverDownloadMP4()
}

func (manager *nativeDownloads) markMissingDownloadFiles() {
	for _, record := range manager.jobs {
		if record.State != "completed" && record.State != "paused" || record.File == "" {
			continue
		}
		path := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
		info, err := os.Stat(path)
		if err == nil && info.Mode().IsRegular() && info.Size() > 0 {
			continue
		}
		record.State = "failed"
		record.StopReason = "missing_file"
		record.Error = "文件已遺失，請重新下載"
	}
}

func nativeHexDirectory(name string) bool {
	if len(name) != 32 {
		return false
	}
	for _, c := range name {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F') {
			return false
		}
	}
	return true
}

func (manager *nativeDownloads) rescanDownloadRecords() []*nativeDownloadRecord {
	entries, err := os.ReadDir(manager.root)
	if err != nil {
		return nil
	}
	var records []*nativeDownloadRecord
	for _, entry := range entries {
		if !entry.IsDir() || len(entry.Name()) != 32 {
			continue
		}
		if !nativeHexDirectory(entry.Name()) {
			continue
		}
		directory := filepath.Join(manager.root, entry.Name())
		dirModTime := time.Now().Unix()
		if info, statErr := os.Stat(directory); statErr == nil {
			dirModTime = info.ModTime().Unix()
		}
		file := ""
		if info, statErr := os.Stat(filepath.Join(directory, "media.mp4")); statErr == nil && info.Mode().IsRegular() && info.Size() > 0 {
			file = "media.mp4"
		} else if info, statErr := os.Stat(filepath.Join(directory, "index.m3u8")); statErr == nil && info.Mode().IsRegular() && info.Size() > 0 {
			file = "index.m3u8"
		} else {
			continue
		}
		title := "已找回下載 "
		if len(entry.Name()) >= 8 {
			title += entry.Name()[:8]
		}
		records = append(records, &nativeDownloadRecord{
			nativeDownloadJob: nativeDownloadJob{
				ID:      entry.Name(),
				Drama:   nativeDrama{ID: entry.Name(), Title: title},
				Index:   1,
				State:   "completed",
				Created: dirModTime,
			},
			File:      file,
			Rescanned: true,
		})
	}
	return records
}

func nativeDownloadWrite(path string, data []byte) error {
	file, err := os.CreateTemp(filepath.Dir(path), ".download-write-")
	if err != nil {
		return err
	}
	temporary := file.Name()
	defer os.Remove(temporary)
	if err = file.Chmod(0600); err == nil {
		_, err = file.Write(data)
	}
	if err == nil {
		err = file.Sync()
	}
	closeErr := file.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(temporary, path)
}

func (manager *nativeDownloads) snapshot() ([]nativeDownloadJob, error) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.loadErr != nil && manager.indexRescue == nil {
		return nil, manager.loadErr
	}
	jobs := make([]nativeDownloadJob, 0, len(manager.jobs))
	for _, record := range manager.jobs {
		if record.Rescanned || nativeDownloadAvailable(record.nativeDownloadJob) {
			job := record.nativeDownloadJob
			job.LANPending = record.LANTransfer
			job.File = record.File
			if claim := manager.finalizing[record.ID]; claim != nil && record.State == "processing" {
				job.ProcessingStage, job.ProcessingProgress = claim.phase, claim.progress
			}
			jobs = append(jobs, job)
		}
	}
	sort.Slice(jobs, func(i, j int) bool {
		if jobs[i].Created == jobs[j].Created {
			return jobs[i].Index < jobs[j].Index
		}
		return jobs[i].Created > jobs[j].Created
	})
	return jobs, nil
}

func (manager *nativeDownloads) enqueue(input nativeInput) (int, error) {
	return manager.enqueueContext(context.Background(), input)
}

func (manager *nativeDownloads) enqueueContext(ctx context.Context, input nativeInput) (int, error) {
	if !nativeDramaAvailable(input.Drama) {
		return 0, errNativeBuildSource
	}
	if _, _, valid := splitProviderDramaID(input.Drama.ID); !valid {
		return 0, errors.New("劇集信息無效")
	}
	if len(input.Entries) == 0 || len(input.Entries) > 500 {
		return 0, errors.New("請選擇 1 至 500 集加入下載")
	}
	for _, entry := range input.Entries {
		if !nativeChapterAvailable(input.Drama, entry.Chapter) {
			return 0, errNativeBuildSource
		}
		if entry.Index < 1 || entry.Index > 2147483647 || len(entry.Chapter.ID) > 2048 {
			return 0, errors.New("下載集数無效")
		}
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.closed || manager.moving || manager.quiescing {
		return 0, errors.New("下載目錄正在迁移或队列已关閉，請稍后重試")
	}
	if manager.loadErr != nil {
		return 0, manager.loadErr
	}
	added := []string{}
	previous := map[string]nativeDownloadRecord{}
	repaired := 0
	tasks := manager.unarchivedCountLocked()
	rollback := func() {
		for id, old := range previous {
			*manager.jobs[id] = old
		}
		for _, id := range added {
			delete(manager.jobs, id)
		}
	}
	for _, entry := range input.Entries {
		if err := ctx.Err(); err != nil {
			rollback()
			return 0, err
		}
		id := nativeDownloadID(input.Drama.ID, entry.Index, entry.Chapter.ID)
		existing := manager.findEpisodeLocked(input.Drama.ID, entry.Index, entry.Chapter)
		if existing != nil {
			if existing.State == "removing" {
				rollback()
				return 0, errors.New("分集正在刪除，請稍後重試")
			}
			if input.Force && manager.hasReadersLocked(existing.ID) {
				rollback()
				return 0, errors.New("分集正在讀取，請結束播放或分享後再修復")
			}
			id = existing.ID
			if input.Force {
				if _, changed := previous[id]; !changed {
					previous[id] = *existing
				}
				existing.Drama = mergeNativeDrama(existing.Drama, input.Drama)
			}
			if input.Force && (existing.State == "failed" || existing.State == "completed" && !manager.localFilesValid(*existing)) {
				if existing.Archived {
					if tasks >= 5000 {
						rollback()
						return 0, errors.New("下載任务已满，請先清理已完成任务")
					}
					tasks++
				}
				repaired++
				existing.Chapter, existing.Quality = entry.Chapter, input.Quality
				existing.State, existing.Error, existing.Archived = "queued", "", false
				existing.StopReason, existing.ErrorCode, existing.RetryAt, existing.RetryCount = "", "", 0, 0
			}
			continue
		}
		if tasks >= 5000 {
			rollback()
			return 0, errors.New("下載記錄已满，請清理不再需要的任务")
		}
		manager.jobs[id] = &nativeDownloadRecord{nativeDownloadJob: nativeDownloadJob{
			ID: id, Drama: input.Drama, Chapter: entry.Chapter, Index: entry.Index,
			Quality: input.Quality, State: "queued", Created: time.Now().UnixMilli()}}
		if err := manager.assignNamedFolder(&manager.jobs[id].nativeDownloadJob); err != nil {
			delete(manager.jobs, id)
			rollback()
			return 0, err
		}
		added = append(added, id)
		tasks++
	}
	if err := manager.saveLocked(); err != nil {
		rollback()
		return 0, err
	}
	manager.scheduleLocked()
	return len(added) + repaired, nil
}

func (manager *nativeDownloads) control(id, action string) error {
	return manager.controlExpected(id, action, "")
}

func (manager *nativeDownloads) controlExpected(id, action, version string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 60*time.Second)
	defer cancel()
	return manager.controlContext(ctx, id, action, version)
}

func (manager *nativeDownloads) controlContext(ctx context.Context, id, action, version string) error {
	if action == "remove" {
		return manager.removeDownload(ctx, id, version)
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.loadErr != nil {
		return manager.loadErr
	}
	if manager.closed || manager.moving {
		return errors.New("下載目錄正在迁移或队列已关閉，請稍后重試")
	}
	if action == "remove" && manager.hasReadersLocked(id) {
		return errors.New("分集正在播放或分享，請結束後再刪除")
	}
	if action == "remove" && manager.mediaBusy {
		return errors.New("請等待合並或导出完成后再刪除分集")
	}
	if version != "" {
		job := manager.jobs[id]
		if job == nil {
			return nil
		}
		if action != "remove" || job.State != "completed" || nativeDownloadVersion(job.nativeDownloadJob) != version {
			return errors.New("原分集已改變，已保留文件")
		}
	}
	previous := map[string]nativeDownloadRecord{}
	cancelIDs := []string{}
	remember := func(job *nativeDownloadRecord) { previous[job.ID] = *job }
	switch action {
	case "pauseAll", "resumeAll":
		for _, job := range manager.jobs {
			if !nativeDownloadAvailable(job.nativeDownloadJob) {
				continue
			}
			if action == "pauseAll" && (job.State == "queued" || job.State == "downloading" || job.State == "waiting" || job.State == "processing") {
				remember(job)
				job.State = "paused"
				job.StopReason = "user"
				cancelIDs = append(cancelIDs, job.ID)
			}
			if action == "resumeAll" && !job.LANTransfer && (job.State == "paused" || job.State == "failed" || job.State == "waiting") {
				remember(job)
				job.State, job.Error, job.Archived = "queued", "", false
				if job.RawReady && !job.MP4Ready {
					job.State = "processing"
				}
				job.StopReason, job.ErrorCode, job.RetryAt, job.RetryCount = "", "", 0, 0
			}
		}
	case "pause", "resume", "remove", "archive", "restore":
		job := manager.jobs[id]
		if job == nil {
			return errors.New("下載任务不存在，請刷新列表")
		}
		if !nativeDownloadAvailable(job.nativeDownloadJob) {
			return errNativeBuildSource
		}
		remember(job)
		switch action {
		case "archive", "restore":
			if job.State != "completed" {
				return errors.New("只能清理已完成的下載任务，未完成的分集請先暫停或取消")
			}
			if action == "restore" && job.Archived && manager.unarchivedCountLocked() >= 5000 {
				return errors.New("下載任务已满，請先清理其他已完成任务；視頻仍保留")
			}
			job.Archived = action == "archive"
		case "pause":
			if job.State == "queued" || job.State == "downloading" || job.State == "waiting" || job.State == "processing" {
				job.State = "paused"
				job.StopReason = "user"
				cancelIDs = append(cancelIDs, id)
			}
		case "resume":
			if job.LANTransfer {
				return errors.New("請連線原來源裝置，再從區網影片選擇複製或搬移以接續傳輸")
			}
			if job.State == "paused" || job.State == "failed" || job.State == "waiting" {
				job.State, job.Error, job.Archived = "queued", "", false
				if job.RawReady && !job.MP4Ready {
					job.State = "processing"
				}
				job.StopReason, job.ErrorCode, job.RetryAt, job.RetryCount = "", "", 0, 0
			}
		case "remove":
			job.State, job.Error = "removing", ""
			cancelIDs = append(cancelIDs, id)
		}
	default:
		return errors.New("不支持的下載操作")
	}
	if err := manager.saveLocked(); err != nil {
		for key, value := range previous {
			*manager.jobs[key] = value
		}
		return err
	}
	for _, key := range cancelIDs {
		if claim := manager.finalizing[key]; claim != nil && claim.verifyCancel != nil {
			claim.verifyCancel()
		}
		if cancel := manager.active[key]; cancel != nil {
			cancel()
		}
	}
	manager.scheduleLocked()
	return nil
}

func (manager *nativeDownloads) scheduleLocked() {
	if manager.loadErr != nil || manager.closed || manager.moving || manager.quiescing {
		return
	}
	manager.applyDownloadPolicyLocked()
	if manager.policyDirty {
		if err := manager.saveLocked(); err != nil {
			return
		}
		manager.policyDirty = false
	}
	if manager.persistence != nil && (manager.persistence.err != nil || manager.persistence.saved < manager.persistence.version) {
		return
	}
	for len(manager.active) < max(1, manager.concurrency) {
		var next *nativeDownloadRecord
		for _, candidate := range manager.jobs {
			if candidate.State != "queued" || manager.active[candidate.ID] != nil || !nativeDownloadAvailable(candidate.nativeDownloadJob) {
				continue
			}
			if next == nil || candidate.Created < next.Created ||
				(candidate.Created == next.Created && candidate.Index < next.Index) {
				next = candidate
			}
		}
		if next == nil {
			return
		}
		ctx, cancel := context.WithCancel(context.Background())
		next.State, next.Error = "downloading", ""
		manager.active[next.ID] = cancel
		if err := manager.saveLocked(); err != nil {
			next.State, next.Error = "failed", err.Error()
			delete(manager.active, next.ID)
			cancel()
			return
		}
		copy := next.nativeDownloadJob
		manager.workers.Add(1)
		go manager.run(ctx, copy)
	}
}

func (manager *nativeDownloads) progress(id string, downloaded, total int64, progress float64) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	job := manager.jobs[id]
	if job == nil || job.State != "downloading" {
		return
	}
	job.Bytes, job.Total, job.Progress = downloaded, total, max(0, min(progress, 1))
	if time.Since(manager.lastSaved) >= nativeDownloadProgressCheckpoint {
		_ = manager.saveLocked()
	}
}

func (manager *nativeDownloads) run(ctx context.Context, job nativeDownloadJob) {
	defer manager.workers.Done()
	result, err := manager.transfer(ctx, job)
	interrupted := ctx.Err() != nil
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if cancel := manager.active[job.ID]; cancel != nil {
		cancel()
	}
	delete(manager.active, job.ID)
	record := manager.jobs[job.ID]
	if record == nil {
		return
	}
	switch {
	case record.State == "removing":
	case err == nil:
		record.State, record.Progress = "processing", .99
		record.RawReady, record.MP4Ready, record.MP4Token = true, false, ""
		record.File, record.Key, record.ActualQuality = result.file, result.key, result.quality
		record.MimeType = result.mimeType
		record.StopReason, record.ErrorCode, record.RetryAt, record.RetryCount = "", "", 0, 0
		record.Revision++
		record.Error = ""
	case record.State == "downloading":
		record.State = "failed"
		if interrupted {
			record.Error = "下載已中断，点擊重試可继续"
		} else {
			record.Error = publicError(err).Error()
			code, retryable, delay := nativeDownloadRetry(err)
			record.ErrorCode = code
			if code == "storage_low" {
				record.State, record.StopReason = "waiting", "storage"
			} else if retryable && record.RetryCount < 3 {
				delays := []time.Duration{5 * time.Second, 15 * time.Second, 45 * time.Second}
				delay = min(max(delay, delays[record.RetryCount]), 5*time.Minute)
				record.RetryCount++
				record.RetryAt = time.Now().Add(delay).UnixMilli()
				record.State, record.StopReason = "waiting", "retry"
			}
		}
	}
	if saveErr := manager.saveLocked(); saveErr != nil && manager.jobs[job.ID] != nil {
		record.State, record.Error = "failed", saveErr.Error()
	}
	manager.scheduleLocked()
}

func (manager *nativeDownloads) transfer(ctx context.Context, job nativeDownloadJob) (nativeDownloadResult, error) {
	media, err := manager.resolve(ctx, job)
	if err != nil {
		return nativeDownloadResult{}, err
	}
	choices := nativePlaybackChoices(media, job.Quality, nil).media
	if len(choices) == 0 {
		return nativeDownloadResult{}, errors.New("该集没有可用的下載地址")
	}
	if job.RetryCount > 0 {
		sort.SliceStable(choices, func(i, j int) bool {
			return choices[i].Quality < choices[j].Quality
		})
	}
	var result nativeDownloadResult
	for _, option := range choices[:min(3, len(choices))] {
		if err = ctx.Err(); err != nil {
			break
		}
		result, err = manager.transferMedia(ctx, job, option)
		if err == nil {
			return result, nil
		}
	}
	return nativeDownloadResult{}, err
}

func (manager *nativeDownloads) localPlan(drama string, index int, chapters ...Chapter) (nativePlan, bool, error) {
	if !nativeDramaAvailable(nativeDrama{ID: drama}) {
		return nativePlan{}, false, errNativeBuildSource
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.moving {
		return nativePlan{}, false, errors.New("下載目錄正在遷移，請稍後重試本機播放")
	}
	var record *nativeDownloadRecord
	if len(chapters) > 0 {
		record = manager.findEpisodeLocked(drama, index, chapters[0])
	} else {
		for _, candidate := range manager.jobs {
			if candidate.Drama.ID == drama && candidate.Index == index {
				if record != nil {
					return nativePlan{}, false, nil
				}
				record = candidate
			}
		}
	}
	if record == nil {
		return nativePlan{}, false, nil
	}
	if !nativeDownloadAvailable(record.nativeDownloadJob) {
		return nativePlan{}, false, errNativeBuildSource
	}
	if record.State == "processing" {
		return nativePlan{}, false, nil
	}
	if record.State != "completed" {
		if record.File != "" {
			return nativePlan{}, true, errNativeLocalFile
		}
		return nativePlan{}, false, nil
	}
	path := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
	if !manager.localFilesValid(*record) {
		record.State, record.Error = "failed", "本地文件缺失，請重新下載"
		record.Archived = false
		_ = manager.saveLocked()
		return nativePlan{}, true, errNativeLocalFile
	}
	mimeType := nativeNormalizeMediaType(record.MimeType)
	if mimeType == "" {
		mimeType = nativeMediaTypeFromAddress(record.File)
	}
	if len(manager.readers) >= 256 {
		return nativePlan{}, true, errors.New("本機讀取工作較多，請結束其他播放後重試")
	}
	token, err := nativeLANRandom(16)
	if err != nil {
		return nativePlan{}, true, err
	}
	if manager.readers == nil {
		manager.readers = map[string]string{}
	}
	session := "local-read:" + token
	manager.readers[session] = record.ID
	return nativePlan{Session: session, MimeType: mimeType, URL: path, Key: record.Key, Local: true, Quality: record.ActualQuality,
		Qualities: []int{}, Headers: map[string]string{}, RouteCount: 1}, true, nil
}

func (manager *nativeDownloads) close() {
	manager.closeOnce.Do(manager.closeDownloads)
}

func (manager *nativeDownloads) closeDownloads() {
	manager.policyStopOnce.Do(func() {
		if manager.policyStop != nil {
			close(manager.policyStop)
		}
	})
	manager.mu.Lock()
	manager.closed = true
	for _, item := range manager.lanDescriptions {
		item.cancel()
	}
	for id, cancel := range manager.active {
		if job := manager.jobs[id]; job != nil && job.State == "downloading" {
			job.State = "paused"
			job.StopReason = "interrupted"
		}
		cancel()
	}
	_ = manager.saveLocked()
	manager.mu.Unlock()
	manager.workers.Wait()
	manager.fileWorkers.Wait()
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	if err := manager.flushDownloads(ctx); err != nil && manager.engine != nil {
		manager.engine.downloader.recordDiagnostic(diagnosticEvent{Level: "error", Event: "download_save", Message: err.Error()})
	}
	manager.mu.Lock()
	state := manager.persistence
	manager.mu.Unlock()
	if state != nil {
		state.stopOnce.Do(func() { close(state.stop) })
		<-state.done
	}
}

func nativeDownloadError(status int) error {
	return &nativeDownloadFailure{code: "http_" + strconv.Itoa(status), retryable: status == 408 || status == 429 || status >= 500 && status <= 599, message: fmt.Sprintf("媒体服务器返回 HTTP %d，請稍后重試", status)}
}

func (manager *nativeDownloads) findEpisodeLocked(drama string, index int, chapter Chapter) *nativeDownloadRecord {
	if chapter.ID == "" {
		record := manager.jobs[nativeDownloadID(drama, index)]
		if record != nil && record.Chapter.ID == "" {
			return record
		}
		return nil
	}
	if record := manager.jobs[nativeDownloadID(drama, index, chapter.ID)]; record != nil && record.Chapter.ID == chapter.ID {
		return record
	}
	var best *nativeDownloadRecord
	for _, record := range manager.jobs {
		if record.Drama.ID != drama || record.Chapter.ID != chapter.ID {
			continue
		}
		if best == nil || record.State == "completed" && best.State != "completed" || (record.State == "completed") == (best.State == "completed") && record.ID < best.ID {
			best = record
		}
	}
	return best
}

func (manager *nativeDownloads) hasReadersLocked(id string) bool {
	for _, job := range manager.readers {
		if job == id {
			return true
		}
	}
	return false
}

func (manager *nativeDownloads) releaseRead(session string) {
	manager.mu.Lock()
	delete(manager.readers, session)
	manager.mu.Unlock()
}
