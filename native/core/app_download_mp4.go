package core

import (
	"context"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
)

type nativeMP4Claim struct {
	token          string
	committing     bool
	verifyCancel   context.CancelFunc
	phase          string
	progress       float64
	deferRequested bool
}
type nativeMP4Commit struct {
	DecodeVerified bool                 `json:"decodeVerified"`
	Token          string               `json:"token"`
	Input          string               `json:"input"`
	Temp           string               `json:"temp"`
	Size           int64                `json:"size"`
	Digest         string               `json:"digest"`
	Record         nativeDownloadRecord `json:"record"`
}

func nativeMP4Digest(file string) (int64, string, error) {
	return nativeMP4DigestContext(context.Background(), file, nil)
}
func nativeMP4DigestContext(ctx context.Context, file string, progress func(int64, int64)) (int64, string, error) {
	input, err := os.OpenFile(file, os.O_RDWR, 0600)
	if err != nil {
		return 0, "", err
	}
	defer input.Close()
	info, err := input.Stat()
	if err != nil {
		return 0, "", err
	}
	if !info.Mode().IsRegular() || info.Size() < 32 {
		return 0, "", errors.New("MP4 成品不完整")
	}
	atoms := map[string]bool{}
	offset := int64(0)
	for count := 0; offset < info.Size() && count < 100000; count++ {
		if err := ctx.Err(); err != nil {
			return 0, "", err
		}
		var header [16]byte
		if _, err := input.ReadAt(header[:8], offset); err != nil {
			return 0, "", errors.New("MP4 容器已截斷")
		}
		size := int64(binary.BigEndian.Uint32(header[:4]))
		minimum := int64(8)
		if size == 1 {
			if _, err := input.ReadAt(header[:], offset); err != nil {
				return 0, "", err
			}
			value := binary.BigEndian.Uint64(header[8:])
			if value > uint64(info.Size()) {
				return 0, "", errors.New("MP4 大小無效")
			}
			size = int64(value)
			minimum = 16
		}
		if size == 0 {
			size = info.Size() - offset
		}
		if size < minimum || size > info.Size()-offset {
			return 0, "", errors.New("MP4 容器大小無效")
		}
		atoms[string(header[4:8])] = true
		offset += size
	}
	if offset != info.Size() || !atoms["ftyp"] || !atoms["moov"] || !atoms["mdat"] {
		return 0, "", errors.New("MP4 缺少必要媒體資料")
	}
	hash := sha256.New()
	buffer := make([]byte, 1024*1024)
	var done int64
	for {
		if err := ctx.Err(); err != nil {
			return 0, "", err
		}
		n, readErr := input.Read(buffer)
		if n > 0 {
			_, _ = hash.Write(buffer[:n])
			done += int64(n)
			if progress != nil {
				progress(done, info.Size())
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return 0, "", readErr
		}
	}
	if done != info.Size() {
		return 0, "", errors.New("MP4 驗證期間檔案大小變更")
	}
	if err := ctx.Err(); err != nil {
		return 0, "", err
	}
	if err := input.Sync(); err != nil {
		return 0, "", err
	}
	return info.Size(), hex.EncodeToString(hash.Sum(nil)), nil
}
func (manager *nativeDownloads) mp4Temporary(job nativeDownloadJob, token string) string {
	return filepath.Join(manager.jobDirectory(job), ".mp4-work-"+token+".mp4")
}
func (manager *nativeDownloads) mp4Journal(job nativeDownloadJob) string {
	return filepath.Join(manager.jobDirectory(job), ".mp4-commit.json")
}
func validMP4Commit(commit nativeMP4Commit, record nativeDownloadRecord) bool {
	_, err := hex.DecodeString(commit.Digest)
	return err == nil && len(commit.Digest) == 64 && nativeLANID.MatchString(commit.Token) && commit.Size > 0 && commit.Record.ID == record.ID && commit.Record.Drama.ID == record.Drama.ID && commit.Record.Folder == record.Folder && commit.Record.Layout == record.Layout && commit.Record.Index == record.Index && commit.Record.Chapter.ID == record.Chapter.ID && commit.Record.File == nativeDownloadEntry(record.nativeDownloadJob, "media.mp4") && commit.Temp == ".mp4-work-"+commit.Token+".mp4" && (commit.Input == nativeDownloadEntry(record.nativeDownloadJob, "media.mp4") || commit.Input == nativeDownloadEntry(record.nativeDownloadJob, "index.m3u8")) && commit.Record.MP4Ready && commit.Record.MP4Token == commit.Token && commit.Record.Key == "" && commit.Record.State == "completed"
}
func (manager *nativeDownloads) readMP4Commit(record nativeDownloadRecord) (*nativeMP4Commit, error) {
	data, err := os.ReadFile(manager.mp4Journal(record.nativeDownloadJob))
	if os.IsNotExist(err) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	var commit nativeMP4Commit
	if len(data) > 1<<20 || json.Unmarshal(data, &commit) != nil || !validMP4Commit(commit, record) {
		return nil, errors.New("MP4 提交記錄無效，原始檔案已保留")
	}
	return &commit, nil
}
func nativeMP4Duration(directory string) float64 {
	entries, err := os.ReadDir(directory)
	if err != nil {
		return 0
	}
	longest := float64(0)
	count := 0
	for _, entry := range entries {
		if entry.IsDir() || !strings.HasSuffix(entry.Name(), ".m3u8") {
			continue
		}
		count++
		if count > 64 {
			break
		}
		info, err := entry.Info()
		if err != nil || info.Size() > 4<<20 {
			continue
		}
		data, err := os.ReadFile(filepath.Join(directory, entry.Name()))
		if err != nil {
			continue
		}
		duration := float64(0)
		for _, line := range strings.Split(string(data), "\n") {
			if value, ok := strings.CutPrefix(strings.TrimSpace(line), "#EXTINF:"); ok {
				value, _, _ = strings.Cut(value, ",")
				seconds, err := strconv.ParseFloat(value, 64)
				if err == nil && seconds > 0 && seconds < 86400 {
					duration += seconds
				}
			}
		}
		if duration > longest && duration < 864000 {
			longest = duration
		}
	}
	return longest
}
func (manager *nativeDownloads) promoteMP4(commit nativeMP4Commit, verified bool) error {
	return manager.promoteMP4Context(context.Background(), commit, verified)
}
func (manager *nativeDownloads) promoteMP4Context(ctx context.Context, commit nativeMP4Commit, verified bool) error {
	job := commit.Record.nativeDownloadJob
	if err := manager.safeDownloadDirectory(manager.jobDirectory(job)); err != nil {
		return err
	}
	target := filepath.Join(manager.namedDirectory(job), commit.Record.File)
	temporary := manager.mp4Temporary(job, commit.Token)
	backup := filepath.Join(manager.jobDirectory(job), ".mp4-previous.mp4")
	if _, err := os.Stat(temporary); err == nil {
		if !verified {
			size, digest, err := nativeMP4DigestContext(ctx, temporary, nil)
			if err != nil || size != commit.Size || digest != commit.Digest {
				return errors.New("MP4 暫存成品無法核對，原始資料已保留")
			}
		}
		if _, err := os.Lstat(target); err == nil {
			if _, err := os.Lstat(backup); !os.IsNotExist(err) {
				return errors.New("MP4 舊檔備援已存在，已保留兩份資料")
			}
			if err := os.Rename(target, backup); err != nil {
				return err
			}
		} else if !os.IsNotExist(err) {
			return err
		}
		if err := os.Rename(temporary, target); err != nil {
			if _, targetErr := os.Lstat(target); os.IsNotExist(targetErr) {
				_ = os.Rename(backup, target)
			}
			return err
		}
	} else if !os.IsNotExist(err) {
		return err
	} else {
		size, digest, err := nativeMP4DigestContext(ctx, target, nil)
		if err != nil || size != commit.Size || digest != commit.Digest {
			return errors.New("MP4 提交結果無法核對，原始資料與備援已保留")
		}
	}
	return nil
}
func (manager *nativeDownloads) cleanMP4(commit nativeMP4Commit) {
	job := commit.Record.nativeDownloadJob
	if commit.Input != commit.Record.File {
		_ = os.Remove(filepath.Join(manager.namedDirectory(job), commit.Input))
	}
	if job.Layout == 1 {
		if manager.safeDownloadDirectory(manager.jobDirectory(job)) == nil {
			_ = os.RemoveAll(manager.jobDirectory(job))
			_ = os.Remove(filepath.Dir(manager.jobDirectory(job)))
		}
	} else {
		_ = os.Remove(filepath.Join(manager.jobDirectory(job), ".mp4-previous.mp4"))
		_ = os.Remove(manager.mp4Journal(job))
	}
}
func (manager *nativeDownloads) releaseMP4Locked(id, token string) {
	if claim := manager.finalizing[id]; claim != nil && claim.token == token {
		delete(manager.finalizing, id)
		delete(manager.readers, token)
	}
}
func (manager *nativeDownloads) claimMP4(id string) (map[string]any, error) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	return manager.claimMP4Locked(id)
}
func (manager *nativeDownloads) claimNextMP4(ctx context.Context) (map[string]any, error) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.loadErr != nil {
		return nil, manager.loadErr
	}
	if manager.closed || manager.moving || manager.quiescing || manager.mediaBusy || len(manager.finalizing) > 0 {
		return map[string]any{}, nil
	}
	jobs := make([]*nativeDownloadRecord, 0)
	for _, record := range manager.jobs {
		if record.State == "processing" && nativeDownloadAvailable(record.nativeDownloadJob) {
			jobs = append(jobs, record)
		}
	}
	sort.Slice(jobs, func(i, j int) bool {
		if jobs[i].Created == jobs[j].Created {
			return jobs[i].ID < jobs[j].ID
		}
		return jobs[i].Created < jobs[j].Created
	})
	for _, record := range jobs {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		plan, err := manager.claimMP4Locked(record.ID)
		if err != nil {
			record.State, record.ErrorCode = "failed", "mp4_prepare"
			record.Error = "後製準備失敗，原始檔案已保留：" + publicError(err).Error()
			if saveErr := manager.saveLocked(); saveErr != nil {
				return nil, saveErr
			}
			continue
		}
		if _, ok := plan["session"].(string); ok {
			return plan, nil
		}
	}
	return map[string]any{}, nil
}
func (manager *nativeDownloads) claimMP4Locked(id string) (map[string]any, error) {
	record := manager.jobs[id]
	if manager.loadErr != nil {
		return nil, manager.loadErr
	}
	if record == nil || !nativeDownloadAvailable(record.nativeDownloadJob) || record.State != "processing" || !record.RawReady || record.MP4Ready || manager.closed || manager.moving || manager.quiescing || manager.mediaBusy || len(manager.finalizing) > 0 || manager.hasReadersLocked(id) || manager.active[id] != nil {
		return map[string]any{}, nil
	}
	recovering, err := manager.readMP4Commit(*record)
	if err != nil {
		return nil, err
	}
	if recovering == nil && !manager.localFilesValid(*record) {
		record.RawReady = false
		record.State, record.ErrorCode, record.Error = "failed", "mp4", "原始下載不完整，請修復或重新下載"
		_ = manager.saveLocked()
		return map[string]any{}, nil
	}
	if recovering == nil {
		if entries, err := os.ReadDir(manager.jobDirectory(record.nativeDownloadJob)); err == nil {
			for _, entry := range entries {
				name := entry.Name()
				token := strings.TrimSuffix(strings.TrimPrefix(name, ".mp4-work-"), ".mp4")
				if !entry.IsDir() && strings.HasPrefix(name, ".mp4-work-") && strings.HasSuffix(name, ".mp4") && nativeLANID.MatchString(token) {
					_ = os.Remove(filepath.Join(manager.jobDirectory(record.nativeDownloadJob), name))
				}
			}
		}
	}
	if free := nativeFreeSpace(manager.root); recovering == nil && free >= 0 && free < record.Bytes+int64(manager.minFreeMiB)*1024*1024 {
		if record.Error != "等待 MP4 封裝所需儲存空間" {
			record.Error = "等待 MP4 封裝所需儲存空間"
			record.ProcessingStage = "等待儲存空間"
			_ = manager.saveLocked()
		}
		return map[string]any{}, nil
	}
	token, err := nativeLANRandom(16)
	if err != nil {
		return nil, err
	}
	if recovering != nil {
		token = recovering.Token
	}
	if err := manager.safeDownloadDirectory(manager.jobDirectory(record.nativeDownloadJob)); err != nil {
		return nil, err
	}
	if err := os.MkdirAll(manager.jobDirectory(record.nativeDownloadJob), 0700); err != nil {
		return nil, err
	}
	if manager.finalizing == nil {
		manager.finalizing = map[string]*nativeMP4Claim{}
	}
	if manager.readers == nil {
		manager.readers = map[string]string{}
	}
	if record.Error != "" || record.ProcessingStage != "" {
		record.Error, record.ProcessingStage, record.ProcessingProgress = "", "", 0
		_ = manager.saveLocked()
	}
	manager.finalizing[id] = &nativeMP4Claim{token: token, phase: "封裝"}
	manager.readers[token] = id
	expected := record.ExpectedDuration
	if expected == 0 && strings.HasSuffix(record.File, ".m3u8") {
		expected = nativeMP4Duration(manager.jobDirectory(record.nativeDownloadJob))
	}
	return map[string]any{"id": id, "session": token, "input": filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File), "output": manager.mp4Temporary(record.nativeDownloadJob, token), "verifyInput": manager.mp4VerificationInput(record.nativeDownloadJob, token, recovering != nil), "decryptionKey": record.Key, "duration": expected, "recovering": recovering != nil}, nil
}
func (manager *nativeDownloads) mp4VerificationInput(job nativeDownloadJob, token string, recovering bool) string {
	temporary := manager.mp4Temporary(job, token)
	if recovering {
		if _, err := os.Stat(temporary); os.IsNotExist(err) {
			return filepath.Join(manager.namedDirectory(job), nativeDownloadEntry(job, "media.mp4"))
		}
	}
	return temporary
}
func (manager *nativeDownloads) processMP4(ctx context.Context, input nativeInput) (map[string]any, error) {
	if input.Command == "next" {
		return manager.claimNextMP4(ctx)
	}
	if input.Command == "begin" {
		return manager.claimMP4(input.JobID)
	}
	manager.mu.Lock()
	record := manager.jobs[input.JobID]
	if manager.loadErr != nil {
		manager.mu.Unlock()
		return nil, manager.loadErr
	}
	if record == nil {
		manager.mu.Unlock()
		return map[string]any{"active": false}, nil
	}
	if record.MP4Ready && input.Session != "" && record.MP4Token == input.Session {
		if input.Command == "release" || input.Command == "fail" {
			manager.releaseMP4Locked(record.ID, input.Session)
			manager.mu.Unlock()
			return map[string]any{"completed": true}, nil
		}
		job := *record
		claim := manager.finalizing[job.ID]
		manager.mu.Unlock()
		if claim != nil && claim.token == input.Session {
			if err := manager.flushDownloads(ctx); err != nil {
				return nil, err
			}
			commit, err := manager.readMP4Commit(job)
			if err != nil {
				return nil, err
			}
			if commit != nil {
				manager.cleanMP4(*commit)
			}
			manager.mu.Lock()
			manager.releaseMP4Locked(job.ID, input.Session)
			manager.mu.Unlock()
		}
		return map[string]any{"completed": true}, nil
	}
	claim := manager.finalizing[record.ID]
	if claim == nil || claim.token != input.Session {
		manager.mu.Unlock()
		return map[string]any{"active": false}, nil
	}
	if input.Command == "defer" {
		if claim.committing {
			claim.deferRequested = true
			if claim.verifyCancel != nil {
				claim.verifyCancel()
			}
			manager.mu.Unlock()
			return map[string]any{"pending": true}, nil
		}
		if record.State == "processing" {
			record.State, record.StopReason, record.Error = "paused", "mp4_verify", "後製提交結果尚未確認，請核對或重試；原始檔案已保留"
		}
		manager.releaseMP4Locked(record.ID, input.Session)
		err := manager.saveLocked()
		manager.mu.Unlock()
		return map[string]any{}, err
	}
	if input.Command == "cancel" {
		if claim.verifyCancel != nil {
			claim.verifyCancel()
		}
		pending := claim.committing
		manager.mu.Unlock()
		return map[string]any{"pending": pending}, nil
	}
	if input.Command == "progress" {
		if !claim.committing && input.Progress >= 0 && input.Progress <= 1 && (input.Phase == "封裝" || input.Phase == "視訊轉碼" || input.Phase == "音訊轉碼" || input.Phase == "字幕封裝" || input.Phase == "完整解碼驗證" || input.Phase == "等待原生工作停止") {
			claim.phase, claim.progress = input.Phase, input.Progress
		}
		manager.mu.Unlock()
		return map[string]any{}, nil
	}
	if input.Command == "status" {
		active, pending, phase, progress := record.State == "processing", claim.committing, claim.phase, claim.progress
		manager.mu.Unlock()
		return map[string]any{"active": active, "pending": pending, "phase": phase, "progress": progress}, nil
	}
	if input.Command == "release" || input.Command == "fail" {
		if claim.committing {
			manager.mu.Unlock()
			return map[string]any{"pending": true}, nil
		}
		manager.releaseMP4Locked(record.ID, input.Session)
		if input.Command == "fail" && record.State == "processing" {
			record.State, record.ErrorCode, record.Error = "failed", "mp4", "MP4 解密或封裝未完成，原始檔案已保留，請重試"
			if message := strings.TrimSpace(input.MP4Error); message != "" {
				runes := []rune(message)
				if len(runes) > 500 {
					runes = runes[:500]
				}
				record.Error = string(runes)
			}
		}
		err := manager.saveLocked()
		manager.mu.Unlock()
		return map[string]any{}, err
	}
	if input.Command != "commit" {
		manager.mu.Unlock()
		return nil, errors.New("MP4 處理操作無效")
	}
	if claim.committing {
		manager.mu.Unlock()
		return map[string]any{"pending": true}, nil
	}
	verifyCtx, cancel := context.WithCancel(ctx)
	claim.committing = true
	claim.verifyCancel, claim.phase, claim.progress = cancel, "驗證 MP4", 0
	defer cancel()
	job := *record
	manager.mu.Unlock()
	defer func() {
		manager.mu.Lock()
		if manager.finalizing[job.ID] == claim {
			claim.committing = false
			claim.verifyCancel = nil
			if claim.deferRequested {
				if record.State == "processing" {
					record.State, record.StopReason, record.Error = "paused", "mp4_verify", "後製提交結果尚未確認，請核對或重試；原始檔案已保留"
					_ = manager.saveLocked()
				}
				manager.releaseMP4Locked(job.ID, input.Session)
			}
		}
		manager.mu.Unlock()
	}()
	commit, err := manager.readMP4Commit(job)
	if err != nil {
		return nil, err
	}
	verified := false
	if commit == nil {
		size, digest, err := nativeMP4DigestContext(verifyCtx, manager.mp4Temporary(job.nativeDownloadJob, input.Session), func(done, total int64) {
			manager.mu.Lock()
			if manager.finalizing[job.ID] == claim && total > 0 {
				claim.progress = float64(done) / float64(total)
			}
			manager.mu.Unlock()
		})
		if err != nil {
			return nil, err
		}
		next := job
		next.File = nativeDownloadEntry(job.nativeDownloadJob, "media.mp4")
		next.Key = ""
		next.MimeType = "video/mp4"
		next.MP4Ready = true
		next.MP4Token = input.Session
		next.State = "completed"
		next.Progress = 1
		next.Bytes, next.Total = size, size
		next.Error, next.ErrorCode, next.StopReason = "", "", ""
		next.Revision++
		commit = &nativeMP4Commit{Token: input.Session, Input: job.File, Temp: filepath.Base(manager.mp4Temporary(job.nativeDownloadJob, input.Session)), Size: size, Digest: digest, Record: next}
		verified = true
	} else if commit.Token != input.Session {
		return nil, errors.New("MP4 提交識別不一致")
	}
	if err := verifyCtx.Err(); err != nil {
		return nil, err
	}
	manager.mu.Lock()
	claim.verifyCancel, claim.phase, claim.progress = nil, "提交與保存", 0
	if manager.jobs[job.ID] != record || record.State != "processing" {
		manager.mu.Unlock()
		return nil, errors.New("MP4 處理已暫停")
	}
	writeJournal := verified || !commit.DecodeVerified
	commit.DecodeVerified = true
	if writeJournal {
		data, err := json.Marshal(commit)
		if err == nil {
			err = nativeDownloadWrite(manager.mp4Journal(job.nativeDownloadJob), data)
		}
		if err != nil {
			manager.mu.Unlock()
			return nil, err
		}
	}
	if err := manager.promoteMP4Context(ctx, *commit, verified); err != nil {
		manager.mu.Unlock()
		return nil, err
	}
	*record = commit.Record
	err = manager.saveLocked()
	manager.mu.Unlock()
	if err == nil {
		err = manager.flushDownloads(ctx)
	}
	if err != nil {
		return nil, err
	}
	manager.cleanMP4(*commit)
	manager.mu.Lock()
	manager.releaseMP4Locked(job.ID, input.Session)
	manager.mu.Unlock()
	return map[string]any{"completed": true}, nil
}
func (manager *nativeDownloads) recoverDownloadMP4() error {
	changed := false
	var cleanup []nativeMP4Commit
	for _, record := range manager.jobs {
		commit, err := manager.readMP4Commit(*record)
		if err != nil {
			return err
		}
		if commit != nil && !commit.DecodeVerified {
			if record.State == "paused" || record.State == "failed" {
				continue
			}
			record.State, record.RawReady, record.MP4Ready = "processing", true, false
			record.ProcessingStage = "等待完整解碼驗證"
			changed = true
			continue
		}
		if commit != nil {
			if err := manager.promoteMP4(*commit, false); err != nil {
				return err
			}
			*record = commit.Record
			cleanup = append(cleanup, *commit)
			changed = true
		}
		if record.State == "completed" && !record.MP4Ready && nativeDownloadAvailable(record.nativeDownloadJob) {
			record.RawReady = true
			record.State = "processing"
			record.Progress = .99
			record.Error = "等待解密與封裝 MP4"
			changed = true
		}
	}
	if changed {
		records := make([]nativeDownloadRecord, 0, len(manager.jobs))
		for _, record := range manager.jobs {
			records = append(records, *record)
		}
		sort.Slice(records, func(i, j int) bool { return records[i].ID < records[j].ID })
		data, err := json.Marshal(records)
		if err != nil {
			return err
		}
		if err := nativeDownloadWrite(filepath.Join(manager.root, "index.json"), data); err != nil {
			return err
		}
		for _, commit := range cleanup {
			manager.cleanMP4(commit)
		}
	}
	return nil
}
func (manager *nativeDownloads) resetMP4Journal(job nativeDownloadJob) error {
	if _, err := os.Stat(manager.mp4Journal(job)); os.IsNotExist(err) {
		return nil
	} else if err != nil {
		return err
	}
	token, err := nativeLANRandom(16)
	if err != nil {
		return err
	}
	if err := os.Rename(manager.mp4Journal(job), filepath.Join(manager.jobDirectory(job), ".mp4-stale-"+token+".json")); err != nil {
		return err
	}
	backup := filepath.Join(manager.jobDirectory(job), ".mp4-previous.mp4")
	if _, err := os.Stat(backup); err == nil {
		return os.Rename(backup, filepath.Join(manager.jobDirectory(job), ".mp4-stale-"+token+".mp4"))
	} else if !os.IsNotExist(err) {
		return err
	}
	return nil
}
