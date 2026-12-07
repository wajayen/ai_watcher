package core

import (
	"encoding/json"
	"path/filepath"
	"sync"
)

type nativeCatalogSnapshot struct {
	version uint64
	disk    nativeCatalogDisk
}

type nativeCatalogWriteResult struct {
	version uint64
	err     error
}

type nativeCatalogWriter struct {
	mu      sync.Mutex
	writeMu sync.Mutex
	pending *nativeCatalogSnapshot
	last    nativeCatalogWriteResult
}

func (writer *nativeCatalogWriter) save(directory string, snapshot *nativeCatalogSnapshot) nativeCatalogWriteResult {
	version := snapshot.version
	writer.mu.Lock()
	if version > writer.last.version && (writer.pending == nil || version > writer.pending.version) {
		writer.pending = snapshot
	}
	writer.mu.Unlock()
	snapshot = nil
	writer.writeMu.Lock()
	defer writer.writeMu.Unlock()
	writer.mu.Lock()
	if writer.last.version >= version {
		result := writer.last
		writer.mu.Unlock()
		return result
	}
	current := writer.pending
	writer.pending = nil
	writer.mu.Unlock()
	body, err := json.Marshal(current.disk)
	if err == nil && len(body) > nativeCatalogMaxBytes {
		err = errNativeCatalogLimit
	}
	if err == nil {
		err = writeNativeCacheFile(filepath.Join(directory, "catalogs.json"), body)
	}
	result := nativeCatalogWriteResult{version: current.version, err: err}
	writer.mu.Lock()
	writer.last = result
	writer.mu.Unlock()
	return result
}

func (engine *nativeEngine) catalogSnapshotLocked() *nativeCatalogSnapshot {
	engine.catalogSaveVersion++
	disk := nativeCatalogDisk{
		Version:         3,
		Catalogs:        make(map[string][]nativeDrama, len(engine.catalogs)),
		States:          make(map[string]nativeCatalogState, len(engine.catalogStates)),
		Categories:      make(map[string][]nativeCategory, len(engine.categoryOptions)),
		HongguoApp:      cloneHongguoCatalogState(engine.hongguoCatalog),
		Recommendations: make(map[string]nativeRecommendationState, len(engine.recommendations)),
	}
	for key, values := range engine.catalogs {
		rows := append([]nativeDrama{}, values...)
		for index := range rows {
			rows[index].Tags = append([]string(nil), rows[index].Tags...)
			if rows[index].VIP != nil {
				value := *rows[index].VIP
				rows[index].VIP = &value
			}
		}
		disk.Catalogs[key] = rows
	}
	for key, value := range engine.catalogStates {
		disk.States[key] = value
	}
	for key, value := range engine.categoryOptions {
		disk.Categories[key] = append([]nativeCategory{}, value...)
	}
	for key, value := range engine.recommendations {
		value.Query.Seen = append([]string(nil), value.Query.Seen...)
		disk.Recommendations[key] = value
	}
	return &nativeCatalogSnapshot{version: engine.catalogSaveVersion, disk: disk}
}
