package core

import (
	"context"
	"time"
)

func (engine *nativeEngine) prepareExit(ctx context.Context) error {
	engine.mu.Lock()
	engine.exiting = true
	for _, task := range engine.sourceTasks {
		task.cancel()
	}
	engine.mu.Unlock()
	engine.readMu.Lock()
	for _, read := range engine.reads {
		if read.cancel != nil {
			read.cancel()
		}
	}
	engine.readMu.Unlock()
	manager := engine.downloads
	manager.mu.Lock()
	manager.quiescing = true
	for _, item := range manager.lanDescriptions {
		item.cancel()
	}
	for id, job := range manager.jobs {
		if job.State == "queued" || job.State == "downloading" || job.State == "waiting" {
			job.State, job.StopReason = "paused", "interrupted"
		}
		if cancel := manager.active[id]; cancel != nil {
			cancel()
		}
	}
	err := manager.saveLocked()
	manager.mu.Unlock()
	if err != nil {
		return err
	}
	ticker := time.NewTicker(20 * time.Millisecond)
	defer ticker.Stop()
	for {
		engine.mu.Lock()
		pending := len(engine.sourceTasks) != 0
		engine.mu.Unlock()
		engine.readMu.Lock()
		for _, read := range engine.reads {
			pending = pending || read.cancel != nil
		}
		engine.readMu.Unlock()
		manager.mu.Lock()
		pending = pending || len(manager.active) != 0 || len(manager.removals) != 0
		manager.mu.Unlock()
		if !pending {
			break
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		case <-ticker.C:
		}
	}
	if err := manager.flushDownloads(ctx); err != nil {
		return err
	}
	engine.mu.Lock()
	defer engine.mu.Unlock()
	return engine.writeCatalogDiskLocked()
}
