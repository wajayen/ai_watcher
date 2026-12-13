package core

import (
	"context"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"time"
)

type nativeLANTransferInput struct {
	URL    string `json:"url"`
	Digest string `json:"digest"`
	Size   int64  `json:"size"`
	Peer   string `json:"peer"`
}

func (manager *nativeDownloads) lanTransfer(ctx context.Context, input nativeInput) (any, error) {
	if input.Command == "describeStart" || input.Command == "describeStatus" || input.Command == "describeCancel" {
		return manager.lanDescription(input)
	}
	if input.Command == "describe" {
		manager.mu.Lock()
		job := manager.jobs[input.JobID]
		if job == nil || job.State != "completed" || !nativeDownloadAvailable(job.nativeDownloadJob) || job.Key != "" || !strings.HasSuffix(job.File, ".mp4") {
			manager.mu.Unlock()
			return nil, errors.New("請先完成 MP4 封裝，再複製或搬移")
		}
		snapshot := *job
		manager.mu.Unlock()
		plan, _, err := manager.localPlan(snapshot.Drama.ID, snapshot.Index, snapshot.Chapter)
		if err != nil {
			return nil, err
		}
		if plan.Session == "" {
			return nil, errors.New("影片已變更")
		}
		defer manager.releaseRead(plan.Session)
		size, digest, err := nativeMP4DigestContext(ctx, plan.URL, nil)
		if err != nil {
			return nil, err
		}
		return map[string]any{"id": snapshot.ID, "version": nativeDownloadVersion(snapshot.nativeDownloadJob), "size": size, "digest": digest}, nil
	}
	if input.Command == "status" {
		manager.mu.Lock()
		defer manager.mu.Unlock()
		job := manager.jobs[input.JobID]
		if job == nil {
			return nil, errors.New("傳輸工作已移除")
		}
		state := job.State
		if state == "completed" && !manager.lanReceipts[job.ID] {
			state = "verifying"
		}
		return map[string]any{"state": state, "bytes": job.Bytes, "total": job.Total, "error": job.Error}, nil
	}
	if input.Command != "begin" {
		return nil, errors.New("不支援此傳輸操作")
	}
	target, err := url.Parse(input.LANTransfer.URL)
	digest, digestErr := hex.DecodeString(input.LANTransfer.Digest)
	if err != nil || target.Scheme != "http" || target.Hostname() != "127.0.0.1" || target.Port() == "" || target.User != nil || target.RawQuery != "" || target.Fragment != "" || digestErr != nil || len(digest) != 32 || input.LANTransfer.Size < 32 || input.LANTransfer.Size > 1<<40 || input.Index < 1 || input.Drama.ID == "" {
		return nil, errors.New("區網檔案描述無效")
	}
	manager.mu.Lock()
	if manager.loadErr != nil || manager.closed || manager.quiescing || manager.moving || manager.mediaBusy {
		manager.mu.Unlock()
		return nil, errors.New("下載儲存區尚未就緒")
	}
	id := nativeDownloadID(input.Drama.ID, input.Index, input.Chapter.ID)
	existing := manager.jobs[id]
	if existing != nil && (!existing.LANTransfer || existing.LANDigest != input.LANTransfer.Digest || existing.LANPeer != input.LANTransfer.Peer || existing.Total != input.LANTransfer.Size || manager.active[id] != nil || (existing.State != "paused" && existing.State != "failed")) {
		manager.mu.Unlock()
		return nil, errors.New("本機已有同集資料，請先保留或刪除後重試；不會覆寫既有影片")
	}
	if manager.unarchivedCountLocked() >= 5000 || len(manager.active) >= 4 {
		manager.mu.Unlock()
		return nil, errors.New("下載工作已達上限，請稍後重試")
	}
	if free := nativeFreeSpace(manager.root); free >= 0 && free < input.LANTransfer.Size+int64(manager.minFreeMiB)*1024*1024 {
		manager.mu.Unlock()
		return nil, errors.New("儲存空間不足，來源檔案已保留")
	}
	job := &nativeDownloadRecord{LANDigest: input.LANTransfer.Digest, LANPeer: input.LANTransfer.Peer, LANTransfer: true, nativeDownloadJob: nativeDownloadJob{ID: id, Drama: input.Drama, Chapter: input.Chapter, Index: input.Index, ActualQuality: input.Quality, State: "downloading", StopReason: "lan-transfer", Total: input.LANTransfer.Size, Created: time.Now().UnixMilli()}}
	if !nativeDownloadAvailable(job.nativeDownloadJob) {
		manager.mu.Unlock()
		return nil, errNativeBuildSource
	}
	if existing != nil {
		job = existing
		job.State, job.Error, job.StopReason = "downloading", "", "lan-transfer"
	} else if err := manager.assignNamedFolder(&job.nativeDownloadJob); err != nil {
		manager.mu.Unlock()
		return nil, err
	}
	work, cancel := context.WithCancel(context.Background())
	if manager.lanReceipts == nil {
		manager.lanReceipts = map[string]bool{}
	}
	manager.lanReceipts[id] = false
	manager.jobs[id] = job
	manager.active[id] = cancel
	manager.workers.Add(1)
	err = manager.saveLocked()
	manager.mu.Unlock()
	if err == nil {
		err = manager.flushDownloads(ctx)
	}
	if err != nil {
		cancel()
		manager.mu.Lock()
		delete(manager.active, id)
		job.State = "failed"
		job.Error = "傳輸工作保存失敗"
		manager.mu.Unlock()
		manager.workers.Done()
		return nil, err
	}
	go manager.receiveLANFile(work, cancel, job, input.LANTransfer)
	return map[string]any{"id": id}, nil
}

func (manager *nativeDownloads) receiveLANFile(ctx context.Context, cancel context.CancelFunc, job *nativeDownloadRecord, input nativeLANTransferInput) {
	defer manager.workers.Done()
	defer cancel()
	err := manager.receiveLANFileData(ctx, job, input)
	manager.mu.Lock()
	delete(manager.active, job.ID)
	if err != nil && manager.jobs[job.ID] == job && (job.State == "downloading" || job.State == "completed") {
		job.State, job.Error = "failed", "區網傳輸中斷或檔案核對失敗，來源已保留；連線原裝置後可接續複製"
	}
	_ = manager.saveLocked()
	manager.mu.Unlock()
	saveErr := manager.flushDownloads(context.Background())
	manager.mu.Lock()
	if err == nil && saveErr == nil && manager.jobs[job.ID] == job && job.State == "completed" {
		manager.lanReceipts[job.ID] = true
	}
	if saveErr != nil && job.State == "completed" {
		job.State = "failed"
		job.Error = "成品保存確認失敗，來源已保留"
	}
	manager.scheduleLocked()
	manager.mu.Unlock()
}

func (manager *nativeDownloads) receiveLANFileData(ctx context.Context, job *nativeDownloadRecord, input nativeLANTransferInput) error {
	manager.mu.Lock()
	snapshot := job.nativeDownloadJob
	manager.mu.Unlock()
	directory := manager.jobDirectory(snapshot)
	if err := manager.safeDownloadDirectory(directory); err != nil {
		return err
	}
	if err := os.MkdirAll(directory, 0700); err != nil {
		return err
	}

	published := filepath.Join(manager.namedDirectory(snapshot), nativeDownloadEntry(snapshot, "media.mp4"))
	if info, statErr := os.Lstat(published); statErr == nil {
		if !info.Mode().IsRegular() {
			return errors.New("目的檔案無效，已保留")
		}
		size, digest, verifyErr := nativeMP4DigestContext(ctx, published, nil)
		if verifyErr != nil || size != input.Size || digest != input.Digest {
			return errors.New("目的檔案已存在且內容不同，已保留")
		}
		manager.mu.Lock()
		defer manager.mu.Unlock()
		if ctx.Err() != nil || manager.jobs[job.ID] != job || job.State != "downloading" {
			return errors.New("傳輸已停止")
		}
		job.File, job.MimeType, job.Key = nativeDownloadEntry(snapshot, "media.mp4"), "video/mp4", ""
		job.MP4Ready, job.LANTransfer = true, false
		job.State, job.StopReason, job.Progress, job.Bytes = "completed", "", 1, input.Size
		job.Revision++
		return manager.saveLocked()
	} else if !os.IsNotExist(statErr) {
		return statErr
	}
	staging := filepath.Join(directory, "lan.part")
	intermediate := filepath.Join(directory, "media.mp4")
	if _, err := os.Lstat(staging); os.IsNotExist(err) {
		if info, err := os.Lstat(intermediate); err == nil {
			if !info.Mode().IsRegular() {
				return errors.New("傳輸中間檔案無效")
			}
			if err := os.Rename(intermediate, staging); err != nil {
				return err
			}
		} else if !os.IsNotExist(err) {
			return err
		}
	}
	offset := int64(0)
	if info, err := os.Lstat(staging); err == nil {
		if !info.Mode().IsRegular() || info.Size() > input.Size {
			return errors.New("傳輸暫存檔案無效")
		}
		offset = info.Size()
	} else if !os.IsNotExist(err) {
		return err
	}
	output, err := os.OpenFile(staging, os.O_CREATE|os.O_WRONLY, 0600)
	if err != nil {
		return err
	}
	defer func() { _ = output.Sync(); _ = output.Close() }()
	done := offset
	if offset < input.Size {
		ctx, stop := context.WithCancel(ctx)
		defer stop()
		idle := time.AfterFunc(30*time.Second, stop)
		defer idle.Stop()
		client := &http.Client{Transport: &http.Transport{Proxy: nil, ResponseHeaderTimeout: 8 * time.Second}, Timeout: 24 * time.Hour, CheckRedirect: func(_ *http.Request, _ []*http.Request) error { return http.ErrUseLastResponse }}
		defer client.CloseIdleConnections()
		request, err := http.NewRequestWithContext(ctx, "GET", input.URL, nil)
		if err != nil {
			return err
		}
		if offset > 0 {
			request.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
		}
		response, err := client.Do(request)
		if err != nil {
			return err
		}
		defer response.Body.Close()
		if response.StatusCode == http.StatusOK {
			offset = 0
			if err := output.Truncate(0); err != nil {
				return err
			}
		} else if response.StatusCode == http.StatusPartialContent {
			start, end, total, valid := nativeDownloadRange(response.Header.Get("Content-Range"))
			if !valid || start != offset || total != input.Size || end != input.Size-1 {
				return errors.New("續傳範圍無效")
			}
		} else {
			return errors.New("檔案回應無效")
		}
		if response.ContentLength != input.Size-offset {
			return errors.New("檔案大小已變更")
		}
		if _, err := output.Seek(offset, io.SeekStart); err != nil {
			return err
		}
		buffer := make([]byte, 256*1024)
		done = offset
		reader := io.LimitReader(response.Body, input.Size-offset+1)
		for {
			n, readErr := reader.Read(buffer)
			if n > 0 {
				idle.Reset(30 * time.Second)
				done += int64(n)
				if done > input.Size {
					return errors.New("檔案超出預期大小")
				}
				if _, err := output.Write(buffer[:n]); err != nil {
					return err
				}
				manager.mu.Lock()
				job.Bytes = done
				job.Progress = float64(done) / float64(input.Size)
				manager.mu.Unlock()
			}
			if readErr == io.EOF {
				break
			}
			if readErr != nil {
				return readErr
			}
		}
		idle.Stop()
	}
	if done != input.Size {
		return io.ErrUnexpectedEOF
	}
	if err := output.Sync(); err != nil {
		return err
	}
	if err := output.Close(); err != nil {
		return err
	}
	size, digest, err := nativeMP4DigestContext(ctx, staging, nil)
	if err != nil {
		if ctx.Err() == nil {
			_ = os.Remove(staging)
		}
		return err
	}
	if size != input.Size || digest != input.Digest {
		_ = os.Remove(staging)
		return errors.New("檔案 SHA-256 不一致")
	}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return err
	}
	if manager.jobs[job.ID] != job || job.State != "downloading" {
		return errors.New("傳輸已停止")
	}
	if err := os.Rename(staging, filepath.Join(directory, "media.mp4")); err != nil {
		return err
	}
	target := filepath.Join(manager.namedDirectory(job.nativeDownloadJob), nativeDownloadEntry(job.nativeDownloadJob, "media.mp4"))
	if _, err := os.Lstat(target); !os.IsNotExist(err) {
		return errors.New("目的檔案已存在，已保留原檔")
	}
	entry, err := manager.publishDownload(job.nativeDownloadJob, "media.mp4")
	if err != nil {
		return err
	}
	job.File, job.MimeType, job.Key = entry, "video/mp4", ""
	job.MP4Ready, job.LANTransfer = true, false
	job.State, job.StopReason = "completed", ""
	job.Progress = 1
	job.Revision++
	return manager.saveLocked()
}
