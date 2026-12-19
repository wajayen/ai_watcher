package core

import (
	"context"
	"encoding/json"
	"errors"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

type nativeDownloadSnapshot struct {
	version uint64
	root    string
	records []nativeDownloadRecord
}

type nativeDownloadPersistence struct {
	stopOnce  sync.Once
	wake      chan struct{}
	stop      chan struct{}
	done      chan struct{}
	changed   chan struct{}
	pending   *nativeDownloadSnapshot
	version   uint64
	saved     uint64
	attempted uint64
	err       error
}

func (manager *nativeDownloads) saveLocked() error {
	if manager.loadErr != nil {
		return manager.loadErr
	}
	if manager.persistence == nil {
		manager.persistence = &nativeDownloadPersistence{wake: make(chan struct{}, 1), stop: make(chan struct{}), done: make(chan struct{}), changed: make(chan struct{})}
		go manager.writeDownloadSnapshots(manager.persistence)
	}
	state := manager.persistence
	records := make([]nativeDownloadRecord, 0, len(manager.jobs))
	for _, job := range manager.jobs {
		copy := *job
		copy.Drama.Tags = append([]string(nil), job.Drama.Tags...)
		copy.Chapter.CurrentEpisode = append(json.RawMessage(nil), job.Chapter.CurrentEpisode...)
		if job.Drama.VIP != nil {
			vip := *job.Drama.VIP
			copy.Drama.VIP = &vip
		}
		records = append(records, copy)
	}
	state.version++
	state.pending = &nativeDownloadSnapshot{version: state.version, root: manager.root, records: records}
	manager.lastSaved = time.Now()
	select {
	case state.wake <- struct{}{}:
	default:
	}
	return nil
}

func (manager *nativeDownloads) writeDownloadSnapshots(state *nativeDownloadPersistence) {
	defer close(state.done)
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-state.stop:
			return
		case <-ticker.C:
			manager.mu.Lock()
			if state.err != nil && !manager.closed && !manager.moving {
				_ = manager.saveLocked()
			}
			manager.mu.Unlock()
		case <-state.wake:
		}
		for {
			manager.mu.Lock()
			snapshot := state.pending
			state.pending = nil
			manager.mu.Unlock()
			if snapshot == nil {
				break
			}
			sort.Slice(snapshot.records, func(i, j int) bool {
				if snapshot.records[i].Created == snapshot.records[j].Created {
					return snapshot.records[i].ID < snapshot.records[j].ID
				}
				return snapshot.records[i].Created < snapshot.records[j].Created
			})
			data, err := json.Marshal(snapshot.records)
			if err == nil && len(data) > 32<<20 {
				err = errors.New("下載記錄超過保存上限")
			}
			if err == nil {
				err = saveNativeDownloadIndex(filepath.Join(snapshot.root, "index.json"), data)
			}
			manager.mu.Lock()
			state.attempted, state.err = snapshot.version, err
			if err == nil {
				state.saved = snapshot.version
			}
			close(state.changed)
			state.changed = make(chan struct{})
			manager.scheduleLocked()
			manager.mu.Unlock()
		}
	}
}

func (manager *nativeDownloads) flushDownloads(ctx context.Context) error {
	manager.mu.Lock()
	state := manager.persistence
	if state == nil {
		err := manager.loadErr
		if manager.indexRescue != nil {
			err = nil
		}
		manager.mu.Unlock()
		return err
	}
	target := state.version
	for {
		if state.saved >= target {
			manager.mu.Unlock()
			return nil
		}
		if state.attempted >= target && state.err != nil {
			manager.mu.Unlock()
			return errors.New("下載變更已保留於記憶體，但索引保存失敗；請檢查空間及權限，恢復後將自動重試")
		}
		changed := state.changed
		manager.mu.Unlock()
		select {
		case <-ctx.Done():
			return errors.New("下載索引仍在保存，請稍後確認狀態")
		case <-changed:
		}
		manager.mu.Lock()
	}
}

func (manager *nativeDownloads) downloadSaveStatus() (bool, string, bool) {
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.indexRescue != nil {
		return false, manager.loadErr.Error(), true
	}
	state := manager.persistence
	if state == nil {
		return false, "", false
	}
	if state.err != nil {
		return state.saved < state.version, "下載索引保存失敗，變更暫存於記憶體；請檢查空間及權限，應用將自動重試。", false
	}
	return state.saved < state.version, "", false
}
