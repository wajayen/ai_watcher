package core

import (
	"context"
	"crypto/sha256"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func lanFileInput(address string, body []byte) nativeInput {
	input := downloadTestInput(1)
	input.Command = "begin"
	input.Index = 1
	input.Chapter = input.Entries[0].Chapter
	input.LANTransfer = nativeLANTransferInput{URL: address, Size: int64(len(body)), Digest: fmt.Sprintf("%x", sha256.Sum256(body))}
	return input
}
func waitLANFile(t *testing.T, manager *nativeDownloads, id string) map[string]any {
	t.Helper()
	deadline := time.Now().Add(8 * time.Second)
	for time.Now().Before(deadline) {
		value, err := manager.lanTransfer(context.Background(), nativeInput{Command: "status", JobID: id})
		if err != nil {
			t.Fatal(err)
		}
		status := value.(map[string]any)
		if status["state"] == "completed" || status["state"] == "failed" || status["state"] == "paused" {
			return status
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("transfer did not settle")
	return nil
}
func TestLANFileVerifiedImportSurvivesRestartWithoutOverwrite(t *testing.T) {
	body := syntheticMP4Container()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", fmt.Sprint(len(body)))
		_, _ = w.Write(body)
	}))
	defer server.Close()
	manager := downloadTestManager(t)
	input := lanFileInput(server.URL+"/clip.mp4", body)
	value, err := manager.lanTransfer(context.Background(), input)
	if err != nil {
		t.Fatal(err)
	}
	id := value.(map[string]any)["id"].(string)
	if state := waitLANFile(t, manager, id)["state"]; state != "completed" {
		t.Fatal(state)
	}
	plan, _, err := manager.localPlan(input.Drama.ID, 1, input.Chapter)
	if err != nil || plan.Session == "" {
		t.Fatal(plan, err)
	}
	if got, err := os.ReadFile(plan.URL); err != nil || string(got) != string(body) {
		t.Fatal("content differs", err)
	}
	manager.releaseRead(plan.Session)
	if _, err = manager.lanTransfer(context.Background(), input); err == nil {
		t.Fatal("duplicate overwrote local media")
	}
	info, err := manager.lanTransfer(context.Background(), nativeInput{Command: "describe", JobID: id})
	if err != nil || info.(map[string]any)["digest"] != input.LANTransfer.Digest {
		t.Fatal(info, err)
	}
	manager.close()
	reopened := newNativeDownloads(manager.engine)
	defer reopened.close()
	plan, _, err = reopened.localPlan(input.Drama.ID, 1, input.Chapter)
	if err != nil || plan.Session == "" {
		t.Fatal("import not durable", err)
	}
	reopened.releaseRead(plan.Session)
}
func TestLANFileRejectsCorruptShortAndRedirectedTransfers(t *testing.T) {
	for _, mode := range []string{"digest", "short", "redirect", "container"} {
		t.Run(mode, func(t *testing.T) {
			body := syntheticMP4Container()
			served := append([]byte(nil), body...)
			if mode == "container" {
				served[4] = 'x'
			}
			server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				if mode == "redirect" {
					http.Redirect(w, r, "http://example.invalid/video", 302)
					return
				}
				w.Header().Set("Content-Length", fmt.Sprint(len(body)))
				if mode == "short" {
					_, _ = w.Write(body[:20])
					return
				}
				_, _ = w.Write(served)
			}))
			defer server.Close()
			manager := downloadTestManager(t)
			input := lanFileInput(server.URL, body)
			if mode == "digest" {
				input.LANTransfer.Digest = fmt.Sprintf("%064d", 0)
			}
			if mode == "container" {
				input.LANTransfer.Digest = fmt.Sprintf("%x", sha256.Sum256(served))
			}
			value, err := manager.lanTransfer(context.Background(), input)
			if err != nil {
				t.Fatal(err)
			}
			id := value.(map[string]any)["id"].(string)
			if state := waitLANFile(t, manager, id)["state"]; state != "failed" {
				t.Fatal("unsafe completion", state)
			}
			if err := manager.controlContext(context.Background(), id, "resume", ""); err == nil {
				t.Fatal("resumed as source download")
			}
			manager.mu.Lock()
			job := *manager.jobs[id]
			manager.mu.Unlock()
			target := filepath.Join(manager.namedDirectory(job.nativeDownloadJob), nativeDownloadEntry(job.nativeDownloadJob, "media.mp4"))
			if _, err := os.Stat(target); !os.IsNotExist(err) {
				t.Fatal("published corrupt media")
			}
		})
	}
}
func TestLANFileCancellationKeepsSourceAndTemporary(t *testing.T) {
	entered := make(chan struct{})
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { close(entered); <-r.Context().Done() }))
	defer server.Close()
	manager := downloadTestManager(t)
	input := lanFileInput(server.URL, syntheticMP4Container())
	value, err := manager.lanTransfer(context.Background(), input)
	if err != nil {
		t.Fatal(err)
	}
	id := value.(map[string]any)["id"].(string)
	<-entered
	if err := manager.controlContext(context.Background(), id, "pause", ""); err != nil {
		t.Fatal(err)
	}
	manager.workers.Wait()
	manager.mu.Lock()
	job := *manager.jobs[id]
	manager.mu.Unlock()
	if job.State != "paused" {
		t.Fatal(job.State)
	}
	if _, err := os.Stat(filepath.Join(manager.jobDirectory(job.nativeDownloadJob), "lan.part")); err != nil {
		t.Fatal("temporary file missing", err)
	}
}
func TestLANFileRejectsNonLoopbackAndInvalidDescriptions(t *testing.T) {
	manager := downloadTestManager(t)
	for _, address := range []string{"http://192.168.1.3:80/video", "https://127.0.0.1:44/video", "http://127.0.0.1:80/video?q=x", "http://user@127.0.0.1:80/video"} {
		if _, err := manager.lanTransfer(context.Background(), lanFileInput(address, syntheticMP4Container())); err == nil {
			t.Fatal(address)
		}
	}
}

func TestLANFileResumesAfterRestartWithFreshURL(t *testing.T) {
	for _, mode := range []string{"range", "full", "invalid-range"} {
		t.Run(mode, func(t *testing.T) {
			body := syntheticMP4Container()
			first := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				w.Header().Set("Content-Length", fmt.Sprint(len(body)))
				_, _ = w.Write(body[:20])
			}))
			manager := downloadTestManager(t)
			input := lanFileInput(first.URL, body)
			input.LANTransfer.Peer = "paired-device"
			value, err := manager.lanTransfer(context.Background(), input)
			if err != nil {
				t.Fatal(err)
			}
			id := value.(map[string]any)["id"].(string)
			if state := waitLANFile(t, manager, id)["state"]; state != "failed" {
				t.Fatal(state)
			}
			manager.close()
			first.Close()
			reopened := newNativeDownloads(manager.engine)
			defer reopened.close()
			requested := make(chan string, 1)
			next := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				requested <- r.Header.Get("Range")
				if mode == "full" {
					w.Header().Set("Content-Length", fmt.Sprint(len(body)))
					_, _ = w.Write(body)
					return
				}
				start := 20
				if mode == "invalid-range" {
					start = 19
				}
				w.Header().Set("Content-Range", fmt.Sprintf("bytes %d-%d/%d", start, len(body)-1, len(body)))
				w.Header().Set("Content-Length", fmt.Sprint(len(body)-start))
				w.WriteHeader(http.StatusPartialContent)
				_, _ = w.Write(body[start:])
			}))
			defer next.Close()
			input.LANTransfer.URL = next.URL
			changed := input
			changed.LANTransfer.Peer = "other-device"
			if _, err := reopened.lanTransfer(context.Background(), changed); err == nil {
				t.Fatal("resumed from different device")
			}
			if _, err := reopened.lanTransfer(context.Background(), input); err != nil {
				t.Fatal(err)
			}
			state := waitLANFile(t, reopened, id)["state"]
			if got := <-requested; got != "bytes=20-" {
				t.Fatal("not resumed", got)
			}
			if mode == "invalid-range" {
				if state != "failed" {
					t.Fatal(state)
				}
				return
			}
			if state != "completed" {
				t.Fatal(state)
			}
			plan, _, err := reopened.localPlan(input.Drama.ID, 1, input.Chapter)
			if err != nil {
				t.Fatal(err)
			}
			defer reopened.releaseRead(plan.Session)
			data, err := os.ReadFile(plan.URL)
			if err != nil || string(data) != string(body) {
				t.Fatal("invalid resumed media", err)
			}
		})
	}
}

func TestLANFileRecoversPublishedAndIntermediateAfterInterruptedCommit(t *testing.T) {
	for _, mode := range []string{"published", "intermediate"} {
		t.Run(mode, func(t *testing.T) {
			body := syntheticMP4Container()
			manager := downloadTestManager(t)
			input := lanFileInput("http://127.0.0.1:1/fresh", body)
			id := nativeDownloadID(input.Drama.ID, input.Index, input.Chapter.ID)
			job := &nativeDownloadRecord{LANTransfer: true, LANDigest: input.LANTransfer.Digest,
				nativeDownloadJob: nativeDownloadJob{ID: id, Drama: input.Drama, Chapter: input.Chapter, Index: 1, State: "paused", Total: int64(len(body))}}
			manager.mu.Lock()
			if err := manager.assignNamedFolder(&job.nativeDownloadJob); err != nil {
				t.Fatal(err)
			}
			manager.jobs[id] = job
			if err := manager.saveLocked(); err != nil {
				t.Fatal(err)
			}
			manager.mu.Unlock()
			target := filepath.Join(manager.jobDirectory(job.nativeDownloadJob), "media.mp4")
			if mode == "published" {
				target = filepath.Join(manager.namedDirectory(job.nativeDownloadJob), nativeDownloadEntry(job.nativeDownloadJob, "media.mp4"))
			}
			if err := os.MkdirAll(filepath.Dir(target), 0700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(target, body, 0600); err != nil {
				t.Fatal(err)
			}
			manager.close()
			reopened := newNativeDownloads(manager.engine)
			defer reopened.close()
			if _, err := reopened.lanTransfer(context.Background(), input); err != nil {
				t.Fatal(err)
			}
			if state := waitLANFile(t, reopened, id)["state"]; state != "completed" {
				t.Fatal(state)
			}
		})
	}
}
