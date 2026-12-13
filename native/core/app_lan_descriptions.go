package core

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"os"
	"strings"
	"sync"
	"time"
)

type nativeLANDescription struct {
	id, path, state, digest, failure string
	job                              nativeDownloadJob
	bytes, size                      int64
	info                             os.FileInfo
	cancel                           context.CancelFunc
	updated                          time.Time
}

func (manager *nativeDownloads) lanDescription(input nativeInput) (any, error) {
	manager.mu.Lock()
	if input.Command != "describeStart" {
		defer manager.mu.Unlock()
		item := manager.lanDescriptions[input.JobID]
		if item == nil {
			return nil, errors.New("來源核對工作已結束")
		}
		if input.Command == "describeCancel" {
			item.cancel()
			if item.state == "preparing" {
				item.state = "cancelled"
			}
			return map[string]any{"cancelled": true}, nil
		}
		if input.Command != "describeStatus" {
			return nil, errors.New("核對操作無效")
		}
		if item.state == "completed" {
			current := manager.jobs[item.job.ID]
			info, err := os.Stat(item.path)
			if current == nil || nativeDownloadVersion(current.nativeDownloadJob) != nativeDownloadVersion(item.job) || err != nil || !os.SameFile(info, item.info) || info.Size() != item.size || !info.ModTime().Equal(item.info.ModTime()) {
				item.state, item.failure = "failed", "來源檔案已變更，原檔已保留"
			}
		}
		return map[string]any{"operation": item.id, "id": item.job.ID, "state": item.state,
			"bytes": item.bytes, "total": item.size, "size": item.size, "digest": item.digest,
			"version": nativeDownloadVersion(item.job), "error": item.failure}, nil
	}
	if manager.closed || manager.quiescing || manager.moving {
		manager.mu.Unlock()
		return nil, errors.New("來源儲存區正在收尾")
	}
	active := 0
	for id, item := range manager.lanDescriptions {
		if item.state == "preparing" {
			active++
		} else if time.Since(item.updated) > 10*time.Minute || len(manager.lanDescriptions) >= 64 {
			delete(manager.lanDescriptions, id)
		}
	}
	if active >= 2 {
		manager.mu.Unlock()
		return nil, errors.New("來源核對工作忙碌，請稍後重試")
	}
	record := manager.jobs[input.JobID]
	if record == nil || record.State != "completed" || !nativeDownloadAvailable(record.nativeDownloadJob) || record.Key != "" || !strings.HasSuffix(record.File, ".mp4") {
		manager.mu.Unlock()
		return nil, errors.New("請先完成 MP4 封裝，再傳輸")
	}
	snapshot := record.nativeDownloadJob
	manager.mu.Unlock()
	plan, _, err := manager.localPlan(snapshot.Drama.ID, snapshot.Index, snapshot.Chapter)
	if err != nil || plan.Session == "" {
		return nil, errors.New("來源檔案無法讀取")
	}
	release := sync.OnceFunc(func() { manager.releaseRead(plan.Session) })
	info, err := os.Stat(plan.URL)
	if err != nil {
		release()
		return nil, errors.New("來源檔案無法讀取")
	}
	var token [16]byte
	if _, err := rand.Read(token[:]); err != nil {
		release()
		return nil, err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
	item := &nativeLANDescription{id: hex.EncodeToString(token[:]), path: plan.URL,
		state: "preparing", job: snapshot, size: info.Size(), info: info, cancel: cancel, updated: time.Now()}
	manager.mu.Lock()
	current := manager.jobs[snapshot.ID]
	active = 0
	for _, candidate := range manager.lanDescriptions {
		if candidate.state == "preparing" {
			active++
		}
	}
	if active >= 2 || manager.closed || manager.moving || manager.quiescing || current == nil || nativeDownloadVersion(current.nativeDownloadJob) != nativeDownloadVersion(snapshot) {
		manager.mu.Unlock()
		cancel()
		release()
		return nil, errors.New("來源工作已變更")
	}
	if manager.lanDescriptions == nil {
		manager.lanDescriptions = map[string]*nativeLANDescription{}
	}
	manager.lanDescriptions[item.id] = item
	digest := manager.describeDigest
	if digest == nil {
		digest = nativeMP4DigestContext
	}
	manager.workers.Add(1)
	manager.mu.Unlock()
	go func() {
		defer manager.workers.Done()
		defer cancel()
		defer release()
		size, checksum, failure := digest(ctx, item.path, func(done, total int64) {
			manager.mu.Lock()
			item.bytes, item.size, item.updated = done, total, time.Now()
			manager.mu.Unlock()
		})
		release()
		manager.mu.Lock()
		defer manager.mu.Unlock()
		if ctx.Err() != nil {
			item.state, item.failure = "cancelled", "來源核對已取消"
		} else if failure != nil {
			item.state, item.failure = "failed", "來源檔案核對失敗，原檔已保留"
		} else {
			item.state, item.size, item.bytes, item.digest = "completed", size, size, checksum
		}
		item.updated = time.Now()
	}()
	return map[string]any{"operation": item.id, "state": "preparing", "size": info.Size()}, nil
}
