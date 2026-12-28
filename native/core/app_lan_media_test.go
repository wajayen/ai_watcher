package core

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func mediaTestLink(t *testing.T) *nativeLANServer {
	t.Helper()
	link, err := newNativeLANServer(t.TempDir(), nativeLANConfig{Name: "Synthetic", Kind: "computer", Account: strings.Repeat("a", 32), User: "Synthetic", Sources: []string{sourceHongguo}}, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(link.close)
	return link
}
func mediaTestPair(left, right *nativeLANServer) {
	left.mu.Lock()
	left.allowedID, left.allowedPin = right.identity.ID, right.pin
	left.mu.Unlock()
	right.mu.Lock()
	right.allowedID, right.allowedPin = left.identity.ID, left.pin
	right.mu.Unlock()
}
func mediaTestOpen(t *testing.T, server, client *nativeLANServer, backendURL string, token string) string {
	t.Helper()
	parsed, _ := url.Parse(backendURL)
	port, _ := strconv.Atoi(parsed.Port())
	if _, err := server.mediaCommand("mediaPublish", nativeLANInput{Token: token, MediaPort: port}); err != nil {
		t.Fatal(err)
	}
	serverPort := server.listener.Addr().(*net.TCPAddr).Port
	result, err := client.mediaCommand("mediaOpen", nativeLANInput{Token: token, DeviceID: server.identity.ID, Pin: client.allowedPin,
		Address: net.JoinHostPort("127.0.0.1", strconv.Itoa(serverPort)), MediaFile: "1.mp4"})
	if err != nil {
		t.Fatal(err)
	}
	return result.(map[string]any)["url"].(string)
}
func mediaTestHTTP() *http.Client {
	return &http.Client{Timeout: 4 * time.Second, Transport: &http.Transport{Proxy: nil}}
}

func TestEncryptedMediaRangeHeadRevocationAndClose(t *testing.T) {
	body := []byte("0123456789abcdefghij")
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "video/mp4")
		http.ServeContent(w, r, "1.mp4", time.Unix(0, 0), bytes.NewReader(body))
	}))
	t.Cleanup(backend.Close)
	server, client := mediaTestLink(t), mediaTestLink(t)
	mediaTestPair(server, client)
	token := strings.Repeat("b", 32)
	playback := mediaTestOpen(t, server, client, backend.URL, token)
	httpClient := mediaTestHTTP()
	t.Cleanup(httpClient.CloseIdleConnections)
	request, _ := http.NewRequest("GET", playback, nil)
	request.Header.Set("Range", "bytes=3-6")
	response, err := httpClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	received, _ := io.ReadAll(response.Body)
	_ = response.Body.Close()
	if response.StatusCode != http.StatusPartialContent || string(received) != "3456" || response.Header.Get("Content-Range") != "bytes 3-6/20" {
		t.Fatalf("range response %d %q %v", response.StatusCode, received, response.Header)
	}
	response, err = httpClient.Head(playback)
	if err != nil {
		t.Fatal(err)
	}
	received, _ = io.ReadAll(response.Body)
	_ = response.Body.Close()
	if response.StatusCode != 200 || response.ContentLength != 20 || len(received) != 0 {
		t.Fatal("HEAD did not preserve media metadata")
	}
	if _, err = server.mediaCommand("mediaUnpublish", nativeLANInput{Token: token}); err != nil {
		t.Fatal(err)
	}
	response, err = httpClient.Get(playback)
	if err != nil {
		t.Fatal(err)
	}
	_ = response.Body.Close()
	if response.StatusCode != http.StatusForbidden {
		t.Fatalf("revoked lease returned %d", response.StatusCode)
	}
	if _, err = client.mediaCommand("mediaClose", nativeLANInput{Token: token}); err != nil {
		t.Fatal(err)
	}
	if response, err = httpClient.Get(playback); err == nil {
		response.Body.Close()
		t.Fatal("closed local gateway still accepted requests")
	}
}

func TestEncryptedMediaRejectsWrongPinAndUnpairedClient(t *testing.T) {
	var requests atomic.Int32
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { requests.Add(1); w.Write([]byte("synthetic")) }))
	t.Cleanup(backend.Close)
	server, client := mediaTestLink(t), mediaTestLink(t)
	mediaTestPair(server, client)
	client.mu.Lock()
	client.allowedPin = strings.Repeat("0", 64)
	client.mu.Unlock()
	playback := mediaTestOpen(t, server, client, backend.URL, strings.Repeat("c", 32))
	httpClient := mediaTestHTTP()
	t.Cleanup(httpClient.CloseIdleConnections)
	response, err := httpClient.Get(playback)
	if err != nil {
		t.Fatal(err)
	}
	_ = response.Body.Close()
	if response.StatusCode != http.StatusBadGateway || requests.Load() != 0 {
		t.Fatal("wrong server certificate reached media")
	}
	attacker := mediaTestLink(t)
	attacker.mu.Lock()
	attacker.allowedID, attacker.allowedPin = server.identity.ID, server.pin
	attacker.mu.Unlock()
	token := strings.Repeat("d", 32)
	playback = mediaTestOpen(t, server, attacker, backend.URL, token)
	response, err = httpClient.Get(playback)
	if err != nil {
		t.Fatal(err)
	}
	_ = response.Body.Close()
	if response.StatusCode != http.StatusForbidden || requests.Load() != 0 {
		t.Fatal("unpaired client reached media")
	}
}

func TestEncryptedMediaClosingGatewayCancelsUpstream(t *testing.T) {
	done := make(chan struct{})
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "video/mp4")
		_, _ = w.Write(bytes.Repeat([]byte("x"), 128*1024))
		w.(http.Flusher).Flush()
		<-r.Context().Done()
		close(done)
	}))
	t.Cleanup(backend.Close)
	server, client := mediaTestLink(t), mediaTestLink(t)
	mediaTestPair(server, client)
	token := strings.Repeat("e", 32)
	playback := mediaTestOpen(t, server, client, backend.URL, token)
	httpClient := mediaTestHTTP()
	t.Cleanup(httpClient.CloseIdleConnections)
	response, err := httpClient.Get(playback)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	buffer := make([]byte, 1)
	if _, err = response.Body.Read(buffer); err != nil {
		t.Fatal(err)
	}
	if _, err = client.mediaCommand("mediaClose", nativeLANInput{Token: token}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-done:
	case <-time.After(3 * time.Second):
		t.Fatal("media close left upstream transfer running")
	}
}

func TestMP4DigestCancellationKeepsOriginal(t *testing.T) {
	prefix := syntheticMP4Container()[:24]
	payload := bytes.Repeat([]byte("v"), 2*1024*1024)
	header := make([]byte, 8)
	binary.BigEndian.PutUint32(header[:4], uint32(len(payload)+8))
	copy(header[4:], "mdat")
	body := append(append(prefix, header...), payload...)
	file := filepath.Join(t.TempDir(), "synthetic.mp4")
	if err := os.WriteFile(file, body, 0600); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	progress := int64(0)
	_, _, err := nativeMP4DigestContext(ctx, file, func(done, total int64) { progress = done; cancel() })
	if !errors.Is(err, context.Canceled) || progress == 0 {
		t.Fatalf("cancellation not observed: %v %d", err, progress)
	}
	if stat, err := os.Stat(file); err != nil || stat.Size() != int64(len(body)) {
		t.Fatal("cancel modified original")
	}
}

func TestMP4SchedulerSkipsFirstEightBusyJobs(t *testing.T) {
	manager, base := namingFixture(t, 1, ".mp4")
	manager.jobs = map[string]*nativeDownloadRecord{}
	manager.readers = map[string]string{}
	var expected string
	for index := 1; index <= 9; index++ {
		record := *base
		record.Index, record.Created = index, int64(index)
		record.ID = nativeDownloadID(record.Drama.ID, index)
		record.State, record.RawReady = "processing", true
		manager.jobs[record.ID] = &record
		if index <= 8 {
			manager.readers[strconv.Itoa(index)] = record.ID
		} else {
			expected = record.ID
			directory := manager.jobDirectory(record.nativeDownloadJob)
			if err := os.MkdirAll(directory, 0700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(filepath.Join(directory, record.File), []byte("raw"), 0600); err != nil {
				t.Fatal(err)
			}
		}
	}
	plan, err := manager.claimNextMP4(context.Background())
	if err != nil || plan["id"] != expected {
		t.Fatalf("eligible ninth job was starved: %v %v", plan, err)
	}
	manager.mu.Lock()
	manager.releaseMP4Locked(expected, plan["session"].(string))
	manager.mu.Unlock()
}
