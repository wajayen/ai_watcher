package core

import (
	"context"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"reflect"
	"strings"
)

type nativeStorageInfo struct {
	Directory string `json:"directory"`
	Bytes     int64  `json:"bytes"`
	Free      int64  `json:"free"`
	Files     int    `json:"files"`
}

func (engine *nativeEngine) storage() (nativeStorageInfo, error) {
	manager := engine.downloads
	manager.mu.Lock()
	root := manager.root
	manager.mu.Unlock()
	info := nativeStorageInfo{Directory: root}
	err := filepath.WalkDir(root, func(path string, entry os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if entry.Type()&os.ModeSymlink != 0 {
			return nil
		}
		if !entry.IsDir() {
			if stat, err := entry.Info(); err == nil {
				info.Bytes += stat.Size()
				info.Files++
			}
		}
		return nil
	})
	if err != nil {
		return info, errors.New("无法读取下载目录，请检查存储设备")
	}
	info.Free = nativeFreeSpace(root)
	return info, nil
}

func nativeDownloadLocation(directory string) string {
	var value struct {
		Directory string `json:"directory"`
	}
	body, _ := os.ReadFile(filepath.Join(directory, "download-location.json"))
	if json.Unmarshal(body, &value) == nil && filepath.IsAbs(value.Directory) {
		return filepath.Clean(value.Directory)
	}
	return filepath.Join(directory, "downloads")
}

func nativeCopyTree(ctx context.Context, source, target string) error {
	return filepath.WalkDir(source, func(path string, entry os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if entry.Type()&os.ModeSymlink != 0 {
			return errors.New("下载目录中包含符号链接，无法迁移")
		}
		relative, err := filepath.Rel(source, path)
		if err != nil {
			return err
		}
		destination := filepath.Join(target, relative)
		if entry.IsDir() {
			return os.MkdirAll(destination, 0700)
		}
		input, err := os.Open(path)
		if err != nil {
			return err
		}
		defer input.Close()
		output, err := os.OpenFile(destination, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
		if err != nil {
			return err
		}
		defer output.Close()
		buffer := make([]byte, 512<<10)
		for {
			if err := ctx.Err(); err != nil {
				return err
			}
			count, readErr := input.Read(buffer)
			if count > 0 {
				written, err := output.Write(buffer[:count])
				if err != nil {
					return err
				}
				if written != count {
					return io.ErrShortWrite
				}
			}
			if readErr == io.EOF {
				break
			}
			if readErr != nil {
				return readErr
			}
		}
		return output.Sync()
	})
}

type nativeMoveFile struct {
	Size     int64
	Modified int64
}

func nativeMoveManifest(ctx context.Context, root string) (map[string]nativeMoveFile, error) {
	result := map[string]nativeMoveFile{}
	err := filepath.WalkDir(root, func(name string, entry os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if err := ctx.Err(); err != nil {
			return err
		}
		if entry.Type()&os.ModeSymlink != 0 {
			return errors.New("下載目錄含符號連結")
		}
		if entry.IsDir() {
			return nil
		}
		info, err := entry.Info()
		if err != nil || !info.Mode().IsRegular() {
			return errors.New("下載檔案無法核對")
		}
		relative, err := filepath.Rel(root, name)
		if err != nil {
			return err
		}
		result[relative] = nativeMoveFile{Size: info.Size(), Modified: info.ModTime().UnixNano()}
		return nil
	})
	return result, err
}

func nativeMovePathsOverlap(first, second string) bool {
	for _, pair := range [][2]string{{first, second}, {second, first}} {
		relative, err := filepath.Rel(pair[0], pair[1])
		if err != nil {
			continue
		}
		if relative != ".." && !strings.HasPrefix(relative, ".."+string(os.PathSeparator)) {
			return true
		}
	}
	return false
}

func (engine *nativeEngine) moveDownloads(ctx context.Context, parent string, exact ...bool) error {
	if !filepath.IsAbs(parent) {
		return errors.New("請選擇有效的儲存目錄")
	}
	useExact := len(exact) > 0 && exact[0]
	target := ""
	if useExact {
		target = filepath.Clean(parent)
		parent = filepath.Dir(target)
		if err := os.MkdirAll(parent, 0700); err != nil {
			return errors.New("無法建立所選目錄的父目錄")
		}
	}
	parent, err := filepath.EvalSymlinks(parent)
	if err != nil {
		return errors.New("無法開啟所選目錄")
	}
	parent, err = filepath.Abs(parent)
	if err != nil {
		return err
	}
	if useExact {
		target = filepath.Join(parent, filepath.Base(target))
	} else {
		target = filepath.Join(parent, "zhenguojian-downloads")
	}
	manager := engine.downloads
	engine.mu.Lock()
	manager.mu.Lock()
	if len(manager.readers) > 0 || len(manager.removals) > 0 {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return errors.New("下載檔案正在播放或區網分享，請結束後再搬移目錄")
	}
	if manager.loadErr != nil || manager.closed || manager.moving || engine.work["media"] || engine.work["mergeQueue"] || engine.work["mergeCleanup"] || engine.work["storage"] {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return errors.New("下載記錄或本機工作尚未就緒，原目錄已保留")
	}
	sourceRoot := manager.root
	source, err := filepath.EvalSymlinks(sourceRoot)
	if err == nil {
		source, err = filepath.Abs(source)
	}
	if err != nil || nativeMovePathsOverlap(source, target) {
		manager.mu.Unlock()
		engine.mu.Unlock()
		if err == nil && source == target {
			return nil
		}
		return errors.New("新舊目錄無法核對或互相包含")
	}
	manager.moving = true
	if engine.work == nil {
		engine.work = map[string]bool{}
	}
	engine.work["storage"] = true
	previous := map[string]string{}
	for id, job := range manager.jobs {
		if job.State == "queued" || job.State == "downloading" {
			previous[id] = job.State
			job.State = "paused"
		}
	}
	err = manager.saveLocked()
	if err != nil {
		for id, state := range previous {
			manager.jobs[id].State = state
		}
		manager.moving = false
		manager.requestPolicyRefresh()
		delete(engine.work, "storage")
		manager.mu.Unlock()
		engine.mu.Unlock()
		return err
	}
	for _, item := range manager.lanDescriptions {
		item.cancel()
	}
	for _, cancel := range manager.active {
		cancel()
	}
	manager.mu.Unlock()
	engine.mu.Unlock()
	defer func() {
		engine.mu.Lock()
		manager.mu.Lock()
		manager.moving = false
		if manager.root != "" {
			if regErr := manager.registerLocalVideosLocked(); regErr != nil {
				engine.downloader.recordDiagnostic(diagnosticEvent{Level: "warning", Event: "local_discovery", Message: fmt.Sprintf("收錄本機影片失敗：%v", regErr)})
			}
		}
		manager.requestPolicyRefresh()
		delete(engine.work, "storage")
		manager.mu.Unlock()
		engine.mu.Unlock()
	}()
	manager.workers.Wait()
	if err := manager.flushDownloads(ctx); err != nil {
		return err
	}
	if err := ctx.Err(); err != nil {
		return err
	}
	before, err := nativeMoveManifest(ctx, source)
	if err != nil {
		return err
	}
	indexBefore, err := os.ReadFile(filepath.Join(source, "index.json"))
	if err != nil {
		return errors.New("無法核對原下載索引")
	}
	targetExists := false
	if info, err := os.Lstat(target); err == nil {
		if !useExact || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 {
			return errors.New("目標已有內容或不是一般目錄，原目錄已保留")
		}
		entries, err := os.ReadDir(target)
		if err != nil || len(entries) > 0 {
			return errors.New("請選擇空資料夾；目標已有檔案，原目錄已保留")
		}
		targetExists = true
	} else if !os.IsNotExist(err) {
		return err
	}
	staging, err := os.MkdirTemp(parent, ".watcher-move-")
	if err != nil {
		return errors.New("無法建立遷移暫存目錄")
	}
	defer os.RemoveAll(staging)
	if err := nativeCopyTree(ctx, source, staging); err != nil {
		return fmt.Errorf("遷移未完成，原目錄已保留：%w", err)
	}
	after, err := nativeMoveManifest(ctx, source)
	if err != nil || !reflect.DeepEqual(before, after) {
		return errors.New("原下載檔案在遷移期間改變，原目錄已保留")
	}
	copied, err := nativeMoveManifest(ctx, staging)
	if err != nil || len(copied) != len(before) {
		return errors.New("遷移檔案數量不符，原目錄已保留")
	}
	for name, info := range before {
		if copy, ok := copied[name]; !ok || copy.Size != info.Size {
			return errors.New("遷移檔案大小不符，原目錄已保留")
		}
	}
	indexAfter, err := os.ReadFile(filepath.Join(staging, "index.json"))
	if err != nil || sha256.Sum256(indexBefore) != sha256.Sum256(indexAfter) {
		return errors.New("遷移索引不一致，原目錄已保留")
	}
	engine.mu.Lock()
	manager.mu.Lock()
	if err := ctx.Err(); err != nil {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return err
	}
	if !manager.moving || manager.closed || manager.root != sourceRoot {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return errors.New("遷移狀態已變更，原目錄已保留")
	}
	if targetExists {
		info, statErr := os.Lstat(target)
		entries, readErr := os.ReadDir(target)
		if statErr != nil || !info.IsDir() || info.Mode()&os.ModeSymlink != 0 || readErr != nil || len(entries) > 0 {
			manager.mu.Unlock()
			engine.mu.Unlock()
			return errors.New("目標已改變，原目錄已保留")
		}
		if err := os.Remove(target); err != nil {
			manager.mu.Unlock()
			engine.mu.Unlock()
			return errors.New("目標已出現內容或無法使用，原目錄已保留")
		}
	} else if _, err := os.Lstat(target); !os.IsNotExist(err) {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return errors.New("目標目錄已出現，原目錄已保留")
	}
	if err := os.Rename(staging, target); err != nil {
		manager.mu.Unlock()
		engine.mu.Unlock()
		return errors.New("無法提交遷移目錄，原目錄已保留")
	}
	data, _ := json.Marshal(map[string]string{"directory": target})
	err = nativeDownloadWrite(filepath.Join(engine.directory, "download-location.json"), data)
	if err == nil {
		manager.root = target
	}
	manager.mu.Unlock()
	engine.mu.Unlock()
	if err != nil {
		_ = os.RemoveAll(target)
		return errors.New("儲存下載位置失敗，原目錄已保留")
	}
	if err := os.RemoveAll(source); err != nil {
		engine.downloader.recordDiagnostic(diagnosticEvent{Level: "warning", Event: "storage_cleanup", Message: "遷移已完成，舊目錄未能完全清理"})
	}
	return nil
}

func (engine *nativeEngine) workLease(id, command string) (int, error) {
	engine.mu.Lock()
	defer engine.mu.Unlock()
	if engine.work == nil {
		engine.work = map[string]bool{}
	}
	if id != "" {
		if id != "media" && id != "storage" && id != "mergeQueue" && id != "mergeCleanup" {
			return 0, errors.New("无效的本地任务")
		}
		if command != "start" && command != "end" {
			return 0, errors.New("无效的本地任务操作")
		}
		manager := engine.downloads
		manager.mu.Lock()
		defer manager.mu.Unlock()
		if command == "start" {
			if engine.work[id] || manager.moving || len(manager.removals) > 0 || id == "media" && engine.work["mergeCleanup"] ||
				id == "mergeCleanup" && engine.work["media"] {
				return 0, errors.New("已有本地任务正在运行，请稍后重试")
			}
			engine.work[id] = true
		} else {
			delete(engine.work, id)
		}
		manager.mediaBusy = engine.work["media"]
	}
	return len(engine.work) + len(engine.sourceTasks), nil
}
