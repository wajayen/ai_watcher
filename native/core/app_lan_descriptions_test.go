package core

import (
	"context"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"testing"
	"time"
)

func descriptionFixture(t *testing.T) (*nativeDownloads, string) {
	t.Helper()
	body := syntheticMP4Container()
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Length", fmt.Sprint(len(body)))
		_, _ = w.Write(body)
	}))
	t.Cleanup(server.Close)
	manager := downloadTestManager(t)
	value, err := manager.lanTransfer(context.Background(), lanFileInput(server.URL, body))
	if err != nil {
		t.Fatal(err)
	}
	id := value.(map[string]any)["id"].(string)
	if waitLANFile(t, manager, id)["state"] != "completed" {
		t.Fatal("import failed")
	}
	return manager, id
}
func descriptionStart(t *testing.T, manager *nativeDownloads, id string) string {
	t.Helper()
	value, err := manager.lanDescription(nativeInput{Command: "describeStart", JobID: id})
	if err != nil {
		t.Fatal(err)
	}
	return value.(map[string]any)["operation"].(string)
}
func descriptionWait(t *testing.T, manager *nativeDownloads, operation string) map[string]any {
	t.Helper()
	for deadline := time.Now().Add(5 * time.Second); time.Now().Before(deadline); {
		value, err := manager.lanDescription(nativeInput{Command: "describeStatus", JobID: operation})
		if err != nil {
			t.Fatal(err)
		}
		result := value.(map[string]any)
		if result["state"] != "preparing" {
			return result
		}
		time.Sleep(time.Millisecond)
	}
	t.Fatal("hash stalled")
	return nil
}
func TestDescriptionCompletesAndDetectsChangedFile(t *testing.T) {
	manager, id := descriptionFixture(t)
	operation := descriptionStart(t, manager, id)
	info := descriptionWait(t, manager, operation)
	if info["state"] != "completed" || info["digest"] == "" || info["bytes"] != info["size"] {
		t.Fatal(info)
	}
	manager.mu.Lock()
	file := manager.lanDescriptions[operation].path
	manager.mu.Unlock()
	if err := os.Chtimes(file, time.Now(), time.Now().Add(time.Hour)); err != nil {
		t.Fatal(err)
	}
	info = descriptionWait(t, manager, operation)
	if info["state"] != "failed" {
		t.Fatal("changed file accepted", info)
	}
}
func TestDescriptionCancellationProgressAndCapacity(t *testing.T) {
	manager, id := descriptionFixture(t)
	started := make(chan struct{}, 2)
	manager.mu.Lock()
	manager.describeDigest = func(ctx context.Context, path string, progress func(int64, int64)) (int64, string, error) {
		progress(12, 36)
		started <- struct{}{}
		<-ctx.Done()
		return 0, "", ctx.Err()
	}
	manager.mu.Unlock()
	operation := descriptionStart(t, manager, id)
	<-started
	second := descriptionStart(t, manager, id)
	<-started
	if _, err := manager.lanDescription(nativeInput{Command: "describeStart", JobID: id}); err == nil {
		t.Fatal("unbounded hashing")
	}
	value, _ := manager.lanDescription(nativeInput{Command: "describeStatus", JobID: operation})
	if value.(map[string]any)["bytes"] != int64(12) {
		t.Fatal(value)
	}
	_, _ = manager.lanDescription(nativeInput{Command: "describeCancel", JobID: operation})
	if descriptionWait(t, manager, operation)["state"] != "cancelled" {
		t.Fatal("cancel failed")
	}
	_, _ = manager.lanDescription(nativeInput{Command: "describeCancel", JobID: second})
	manager.workers.Wait()
	manager.mu.Lock()
	record := manager.jobs[id]
	manager.mu.Unlock()
	if record.State != "completed" {
		t.Fatal("source changed")
	}
}
func TestDescriptionShutdownCancelsWorker(t *testing.T) {
	manager, id := descriptionFixture(t)
	manager.mu.Lock()
	manager.describeDigest = func(ctx context.Context, path string, progress func(int64, int64)) (int64, string, error) {
		<-ctx.Done()
		return 0, "", ctx.Err()
	}
	manager.mu.Unlock()
	descriptionStart(t, manager, id)
	done := make(chan struct{})
	go func() { manager.close(); close(done) }()
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("shutdown blocked on hash")
	}
}
