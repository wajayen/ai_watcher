package core

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func TestLANFaultMatrixPeerRestartAndRecovery(t *testing.T) {
	var unavailable atomic.Bool
	body := syntheticMP4Container()
	backend := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if unavailable.Load() {
			http.Error(w, "offline", 503)
			return
		}
		http.ServeContent(w, r, "1.mp4", time.Unix(0, 0), bytes.NewReader(body))
	}))
	t.Cleanup(backend.Close)
	directory := t.TempDir()
	config := nativeLANConfig{Name: "Synthetic", Kind: "computer", Account: strings.Repeat("a", 32), User: "Synthetic", Sources: []string{sourceHongguo}}
	source, err := newNativeLANServer(directory, config, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(source.close)
	client := mediaTestLink(t)
	mediaTestPair(source, client)
	playback := mediaTestOpen(t, source, client, backend.URL, strings.Repeat("1", 32))
	httpClient := mediaTestHTTP()
	t.Cleanup(httpClient.CloseIdleConnections)
	check := func(address string) {
		t.Helper()
		request, _ := http.NewRequest("GET", address, nil)
		request.Header.Set("Range", "bytes=3-6")
		response, err := httpClient.Do(request)
		if err != nil {
			t.Fatal(err)
		}
		got, err := io.ReadAll(response.Body)
		response.Body.Close()
		if err != nil || response.StatusCode != 206 || !bytes.Equal(got, body[3:7]) {
			t.Fatal("range recovery failed", response.StatusCode, got, err)
		}
	}
	check(playback)
	unavailable.Store(true)
	response, err := httpClient.Get(playback)
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode < 400 {
		t.Fatal("unavailable source accepted")
	}
	unavailable.Store(false)
	check(playback)
	pin, id := source.pin, source.identity.ID
	source.close()
	response, err = httpClient.Get(playback)
	if err == nil {
		response.Body.Close()
		if response.StatusCode < 400 {
			t.Fatal("closed peer still serves media")
		}
	}
	restarted, err := newNativeLANServer(directory, config, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(restarted.close)
	if restarted.pin != pin || restarted.identity.ID != id {
		t.Fatal("process restart changed trust identity")
	}
	mediaTestPair(restarted, client)
	playback = mediaTestOpen(t, restarted, client, backend.URL, strings.Repeat("2", 32))
	check(playback)
	reverse := mediaTestOpen(t, client, restarted, backend.URL, strings.Repeat("3", 32))
	check(reverse)
}
