package core

import (
	"context"
	"encoding/json"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

func TestLANReceiverRestartKeepsIdentityAndRefreshesAddresses(t *testing.T) {
	engine := &nativeEngine{directory: t.TempDir()}
	invoke := func(command string, input nativeLANInput) map[string]any {
		t.Helper()
		data, _ := json.Marshal(input)
		result, err := engine.nativeLAN(context.Background(), command, data)
		if err != nil {
			t.Fatal(err)
		}
		value, _ := result.(map[string]any)
		return value
	}
	t.Cleanup(func() {
		data, _ := json.Marshal(nativeLANInput{})
		_, _ = engine.nativeLAN(context.Background(), "stop", data)
	})
	if invoke("networkState", nativeLANInput{})["alive"] != false {
		t.Fatal("missing receiver was not detected")
	}
	config := nativeLANConfig{Name: "Synthetic", Kind: "computer", Account: strings.Repeat("a", 32), User: "Synthetic", Sources: []string{sourceHongguo}}
	first := invoke("start", nativeLANInput{Config: config})
	generation := first["generation"].(string)
	refreshed := invoke("networkChanged", nativeLANInput{Generation: generation})
	if refreshed["alive"] != true || refreshed["deviceId"] != first["deviceId"] || refreshed["pin"] != first["pin"] {
		t.Fatal("network refresh changed trust")
	}
	engine.lan.mu.Lock()
	engine.lan.mediaActive = 1
	engine.lan.mu.Unlock()
	if invoke("networkState", nativeLANInput{Generation: generation})["mediaActive"] != true {
		t.Fatal("streaming not reported")
	}
	engine.lan.mu.Lock()
	engine.lan.mediaActive = 0
	engine.lan.mediaLastActivity = time.Now().Add(-11 * time.Second)
	engine.lan.mu.Unlock()
	if invoke("networkState", nativeLANInput{Generation: generation})["mediaActive"] != false {
		t.Fatal("idle receiver still requests streaming mode")
	}
	invoke("stop", nativeLANInput{Generation: generation})
	if invoke("networkState", nativeLANInput{Generation: generation})["alive"] != false {
		t.Fatal("stale generation appears alive")
	}
	next := invoke("start", nativeLANInput{Config: config})
	if next["generation"] == generation || next["deviceId"] != first["deviceId"] || next["pin"] != first["pin"] {
		t.Fatal("restart did not preserve persisted identity")
	}
}

func TestLANMediaIdleReadTimesOut(t *testing.T) {
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	connection := nativeMediaIdleConn{Conn: left, timeout: 50 * time.Millisecond}
	_, err := connection.Read(make([]byte, 1))
	if failure, ok := err.(net.Error); !ok || !failure.Timeout() {
		t.Fatalf("stalled read did not time out: %v", err)
	}
}
func TestLANMediaReadProgressRenewsDeadline(t *testing.T) {
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	connection := nativeMediaIdleConn{Conn: left, timeout: 200 * time.Millisecond}
	go func() {
		defer right.Close()
		for i := 0; i < 12; i++ {
			time.Sleep(25 * time.Millisecond)
			if _, err := right.Write([]byte{1}); err != nil {
				return
			}
		}
	}()
	data, err := io.ReadAll(connection)
	if err != nil || len(data) != 12 {
		t.Fatalf("progressing stream was cut off: %d %v", len(data), err)
	}
}
