package core

import (
	"context"
	"errors"
	"time"
)

func (manager *nativeDownloads) removeDownload(ctx context.Context, id, version string) error {
	manager.mu.Lock()
	if manager.loadErr != nil {
		err := manager.loadErr
		manager.mu.Unlock()
		return err
	}
	if manager.closed || manager.moving || manager.mediaBusy || manager.removals[id] {
		manager.mu.Unlock()
		return errors.New("下載檔案正由其他工作處理，請稍後重試")
	}
	job := manager.jobs[id]
	if job == nil {
		manager.mu.Unlock()
		return nil
	}
	if !nativeDownloadAvailable(job.nativeDownloadJob) {
		manager.mu.Unlock()
		return errNativeBuildSource
	}
	if manager.hasReadersLocked(id) {
		manager.mu.Unlock()
		return errors.New("分集正在播放或分享，請結束後再刪除")
	}
	if version != "" && ((job.State != "completed" && job.State != "removing") || nativeDownloadVersion(job.nativeDownloadJob) != version) {
		manager.mu.Unlock()
		return errors.New("原分集已改變，已保留檔案")
	}
	if manager.removals == nil {
		manager.removals = map[string]bool{}
	}
	manager.removals[id] = true
	manager.fileWorkers.Add(1)
	job.State, job.Error = "removing", ""
	removing := job.nativeDownloadJob
	err := manager.saveLocked()
	if claim := manager.finalizing[id]; claim != nil && claim.verifyCancel != nil {
		claim.verifyCancel()
	}
	if cancel := manager.active[id]; cancel != nil {
		cancel()
	}
	manager.mu.Unlock()
	defer func() {
		manager.fileWorkers.Done()
		manager.mu.Lock()
		delete(manager.removals, id)
		manager.mu.Unlock()
	}()
	if err != nil {
		return err
	}
	if err = manager.flushDownloads(ctx); err != nil {
		return err
	}
	ticker := time.NewTicker(20 * time.Millisecond)
	defer ticker.Stop()
	for {
		manager.mu.Lock()
		active := manager.active[id] != nil || manager.finalizing[id] != nil
		manager.mu.Unlock()
		if !active {
			break
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
		}
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	err = manager.removeJobFiles(removing)
	manager.mu.Lock()
	if err == nil {
		delete(manager.jobs, id)
		delete(manager.lanReceipts, id)
	} else if current := manager.jobs[id]; current != nil {
		current.Error = "刪除尚未完成，請重試；重啟時會依已保存的刪除意圖續作"
	}
	saveErr := manager.saveLocked()
	manager.mu.Unlock()
	if err != nil {
		return errors.New("檔案正在使用或無法刪除，已保留刪除意圖，請重試")
	}
	if saveErr != nil {
		return saveErr
	}
	return manager.flushDownloads(ctx)
}
