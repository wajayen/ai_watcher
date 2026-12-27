package core

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

var nativeLocalVideoExtensions = map[string]bool{
	".mp4": true, ".m4v": true, ".mkv": true, ".ts": true, ".webm": true,
}

// nativeLocalEpisodeIndex 從檔名取集數（01.mp4、第3集.mp4），取不到回 1。
func nativeLocalEpisodeIndex(name string) int {
	digits := strings.Map(func(r rune) rune {
		if r >= '0' && r <= '9' {
			return r
		}
		return -1
	}, name)
	if digits == "" {
		return 1
	}
	value, err := strconv.Atoi(digits)
	if err != nil || value < 1 || value > 2147483647 {
		return 1
	}
	return value
}

// registerLocalVideosLocked 掃描下載目錄，把索引外既有的影片自動收錄為已完成下載，
// 變更目錄後原有影片即可直接播放。呼叫端必須持有 manager.mu。
func (manager *nativeDownloads) registerLocalVideosLocked() error {
	if manager.closed || manager.moving || manager.loadErr != nil || manager.root == "" {
		return nil
	}
	referenced := map[string]bool{}
	for _, record := range manager.jobs {
		if record.File == "" {
			continue
		}
		path := filepath.Join(manager.namedDirectory(record.nativeDownloadJob), record.File)
		referenced[strings.ToLower(filepath.Clean(path))] = true
	}
	added := 0
	var walk func(dir string, depth int) error
	walk = func(dir string, depth int) error {
		entries, err := os.ReadDir(dir)
		if err != nil {
			if depth == 0 {
				return err
			}
			return nil
		}
		for _, entry := range entries {
			name := entry.Name()
			if strings.HasPrefix(name, ".") {
				continue
			}
			path := filepath.Join(dir, name)
			if entry.IsDir() {
				if depth >= 4 {
					continue
				}
				if err := walk(path, depth+1); err != nil {
					return err
				}
				continue
			}
			if !nativeLocalVideoExtensions[strings.ToLower(filepath.Ext(name))] {
				continue
			}
			clean := filepath.Clean(path)
			if referenced[strings.ToLower(clean)] {
				continue
			}
			relative, err := filepath.Rel(manager.root, clean)
			if err != nil {
				continue
			}
			folder := filepath.ToSlash(filepath.Dir(relative))
			info, err := os.Stat(clean)
			if err != nil || !info.Mode().IsRegular() || info.Size() == 0 {
				continue
			}
			title := filepath.Base(folder)
			if folder == "." || title == "" {
				title = strings.TrimSuffix(name, filepath.Ext(name))
			}
			index := nativeLocalEpisodeIndex(strings.TrimSuffix(name, filepath.Ext(name)))
			dramaID := sourceHongguo + ":" + nativeDownloadID(title+"\x00"+folder, index)
			if _, exists := manager.jobs[dramaID]; exists {
				continue
			}
			sourceID := "local-" + strings.TrimPrefix(dramaID[:12], "local-")
			chapterSourceID := sourceID
			currentEpisode, err := json.Marshal(index)
			if err != nil {
				continue
			}
			job := nativeDownloadJob{
				ID: dramaID,
				Drama: nativeDrama{
					ID:       dramaID,
					Source:   sourceHongguo,
					SourceID: sourceID,
					Title:    title,
				},
				Chapter: Chapter{
					ID:             sourceHongguo + ":" + chapterSourceID,
					Title:          name,
					CurrentEpisode: currentEpisode,
					MediaSize:      info.Size(),
				},
				Index:    index,
				State:    "completed",
				Folder:   folder,
				File:     name,
				Bytes:    info.Size(),
				Total:    info.Size(),
				Progress: 1,
				Created:  info.ModTime().Unix(),
				MimeType: nativeMediaTypeFromAddress(name),
			}
			manager.jobs[dramaID] = &nativeDownloadRecord{nativeDownloadJob: job, File: name}
			referenced[strings.ToLower(clean)] = true
			added++
		}
		return nil
	}
	if err := walk(manager.root, 0); err != nil {
		return err
	}
	if added > 0 {
		if err := manager.saveLocked(); err != nil {
			return fmt.Errorf("收錄本機影片後保存索引失敗：%w", err)
		}
	}
	return nil
}
