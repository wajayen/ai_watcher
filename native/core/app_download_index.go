package core

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const nativeDownloadIndexLimit = 32 << 20

type nativeDownloadIndexRescue struct {
	digest  [32]byte
	missing bool
}

func readNativeDownloadIndex(path string) ([]byte, error) {
	info, err := os.Lstat(path)
	if err != nil {
		return nil, err
	}
	if !info.Mode().IsRegular() || info.Size() > nativeDownloadIndexLimit {
		return nil, errors.New("下載索引不是一般檔案或超過容量上限")
	}
	file, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer file.Close()
	data, err := io.ReadAll(io.LimitReader(file, nativeDownloadIndexLimit+1))
	if err == nil && len(data) > nativeDownloadIndexLimit {
		err = errors.New("下載索引超過容量上限")
	}
	return data, err
}

func validDownloadIndexRecord(record *nativeDownloadRecord) bool {
	if record == nil || record.Index < 1 || record.RetryCount < 0 || record.RetryCount > 3 || record.RetryAt < 0 ||
		(record.ID != nativeDownloadID(record.Drama.ID, record.Index) && record.ID != nativeDownloadID(record.Drama.ID, record.Index, record.Chapter.ID)) {
		return false
	}
	switch record.Layout {
	case 0:
		if record.Folder != "" && record.Folder != record.Drama.Source+"/"+record.ID {
			return false
		}
	case 1:
		if !nativeDownloadNamedFolder(record.nativeDownloadJob) {
			return false
		}
	default:
		return false
	}
	if record.File != "" && record.File != nativeDownloadEntry(record.nativeDownloadJob, "media.mp4") && record.File != nativeDownloadEntry(record.nativeDownloadJob, "index.m3u8") {
		return false
	}
	switch record.State {
	case "removing", "downloading", "queued", "waiting", "paused", "failed", "completed", "processing":
		return true
	}
	return false
}

func decodeDownloadIndex(data []byte) ([]*nativeDownloadRecord, int, error) {
	var rows []json.RawMessage
	if json.Unmarshal(data, &rows) != nil || rows == nil {
		return nil, 0, errors.New("下載索引無法解析")
	}
	candidates := make([]*nativeDownloadRecord, 0, len(rows))
	ids, folders := map[string]int{}, map[string]int{}
	for _, row := range rows {
		var record *nativeDownloadRecord
		if json.Unmarshal(row, &record) != nil || !validDownloadIndexRecord(record) {
			continue
		}
		ids[record.ID]++
		if record.Layout == 1 {
			folders[strings.ToLower(record.Folder)]++
		}
		candidates = append(candidates, record)
	}
	pick := func(current, candidate *nativeDownloadRecord) *nativeDownloadRecord {
		if candidate.State == "completed" && current.State != "completed" {
			return candidate
		}
		if current.State == "completed" && candidate.State != "completed" {
			return current
		}
		if candidate.Created > current.Created {
			return candidate
		}
		return current
	}
	bestByID := map[string]*nativeDownloadRecord{}
	bestByFolder := map[string]*nativeDownloadRecord{}
	for _, record := range candidates {
		if current, ok := bestByID[record.ID]; !ok || pick(current, record) == record {
			bestByID[record.ID] = record
		}
		if record.Layout == 1 {
			folder := strings.ToLower(record.Folder)
			if current, ok := bestByFolder[folder]; !ok || pick(current, record) == record {
				bestByFolder[folder] = record
			}
		}
	}
	selected := map[*nativeDownloadRecord]bool{}
	for _, record := range bestByID {
		selected[record] = true
	}
	for _, record := range bestByFolder {
		selected[record] = true
	}
	records := make([]*nativeDownloadRecord, 0, len(selected))
	for _, record := range candidates {
		if selected[record] {
			records = append(records, record)
		}
	}
	_ = ids
	_ = folders
	return records, len(rows) - len(records), nil
}

func (manager *nativeDownloads) loadDownloadRecords(records []*nativeDownloadRecord) {
	for _, record := range records {
		record.Drama = migrateNativeDrama(record.Drama)
		switch record.State {
		case "removing", "downloading", "queued":
			record.State, record.Error = "paused", "上次工作已中斷"
			record.StopReason = "interrupted"
		}
		manager.jobs[record.ID] = record
	}
}

func (manager *nativeDownloads) readDownloadIndex() ([]*nativeDownloadRecord, error) {
	primary := filepath.Join(manager.root, "index.json")
	backup := filepath.Join(manager.root, "index.last-good.json")
	data, err := readNativeDownloadIndex(primary)
	missing := os.IsNotExist(err)
	primaryFailed := err != nil && !missing
	var records []*nativeDownloadRecord
	var rejected int
	var decodeErr error
	if !primaryFailed {
		records, rejected, decodeErr = decodeDownloadIndex(data)
		if decodeErr == nil && rejected == 0 {
			return records, nil
		}
	}
	reason := fmt.Sprintf("已隔離 %d 筆無效或衝突的下載記錄", rejected)
	if len(records) == 0 || decodeErr != nil || primaryFailed {
		fallback, backupErr := readNativeDownloadIndex(backup)
		if missing && os.IsNotExist(backupErr) {
			return nil, nil
		}
		if backupErr != nil {
			if primaryFailed {
				return nil, fmt.Errorf("無法讀取下載索引且備份不可用：%w", err)
			}
			return nil, errors.New("無法從下載索引救援記錄，已保留索引及影片")
		}
		var invalid int
		records, invalid, decodeErr = decodeDownloadIndex(fallback)
		if decodeErr != nil || invalid != 0 {
			return nil, errors.New("下載索引與備份均無法救援，已保留索引及影片")
		}
		reason = "已載入最後有效的下載索引"
		if primaryFailed {
			missing, data = false, fallback
		}
	}
	manager.indexRescue = &nativeDownloadIndexRescue{digest: sha256.Sum256(data), missing: missing}
	manager.loadDownloadRecords(records)
	return nil, errors.New(reason + "。目前只能讀取，請確認後保存救援索引。")
}

func saveNativeDownloadIndex(path string, data []byte) error {
	if len(data) > nativeDownloadIndexLimit {
		return errors.New("下載索引超過保存上限")
	}
	if err := nativeDownloadWrite(path, data); err != nil {
		return err
	}
	return nativeDownloadWrite(filepath.Join(filepath.Dir(path), "index.last-good.json"), data)
}

func (manager *nativeDownloads) repairDownloadIndex() error {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	rescue := manager.indexRescue
	if rescue == nil || manager.loadErr == nil || manager.closed || manager.moving || manager.mediaBusy || manager.quiescing {
		return errors.New("下載索引目前無法保存救援結果")
	}
	primary := filepath.Join(manager.root, "index.json")
	data, err := readNativeDownloadIndex(primary)
	if rescue.missing {
		if !os.IsNotExist(err) {
			return errors.New("下載索引已變更，請重新載入後再救援")
		}
	} else if err != nil {
		// 主索引不可讀（超過容量上限或 IO 錯誤）：跳過摘要核對與損壞歸檔，直接以救援記錄覆寫主索引
	} else {
		if sha256.Sum256(data) != rescue.digest {
			return errors.New("下載索引已變更，請重新載入後再救援")
		}
		archive := filepath.Join(manager.root, fmt.Sprintf("index.damaged-%x.json", rescue.digest))
		existing, archiveErr := readNativeDownloadIndex(archive)
		if os.IsNotExist(archiveErr) {
			if err := nativeDownloadWrite(archive, data); err != nil {
				return err
			}
			existing, archiveErr = readNativeDownloadIndex(archive)
		}
		if archiveErr != nil || sha256.Sum256(existing) != rescue.digest {
			return errors.New("無法核對原始下載索引備份")
		}
	}
	records := make([]*nativeDownloadRecord, 0, len(manager.jobs))
	for _, record := range manager.jobs {
		records = append(records, record)
	}
	encoded, err := json.Marshal(records)
	if err != nil {
		return err
	}
	if err := nativeDownloadWrite(filepath.Join(manager.root, "index.last-good.json"), encoded); err != nil {
		return err
	}
	if err := nativeDownloadWrite(primary, encoded); err != nil {
		return err
	}
	manager.indexRescue, manager.loadErr = nil, nil
	if manager.policyStop != nil {
		go manager.watchDownloadPolicy()
	}
	return nil
}
