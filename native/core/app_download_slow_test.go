package core

import (
	"context"
	"testing"
	"time"
)

func TestSlowSpeedDetectionTriggersOnlyWhenSustained(t *testing.T) {
	base := time.Now()
	fast := make([]nativeDownloadChunk, nativeSlowWindowChunks)
	slow := make([]nativeDownloadChunk, nativeSlowWindowChunks)
	for index := range fast {
		fast[index] = nativeDownloadChunk{at: base.Add(time.Duration(index) * 100 * time.Millisecond), bytes: 96 << 10}
		slow[index] = nativeDownloadChunk{at: base.Add(time.Duration(index) * time.Second), bytes: 4 << 10}
	}
	if nativeSlowSpeedDetected(fast) {
		t.Fatal("fast transfer flagged as slow")
	}
	if !nativeSlowSpeedDetected(slow) {
		t.Fatal("sustained slow transfer not flagged")
	}
	if nativeSlowSpeedDetected(slow[:nativeSlowWindowChunks-1]) {
		t.Fatal("partial window flagged")
	}
}

func TestSleepContextHonorsCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if err := nativeSleepContext(ctx, 5*time.Second); err == nil {
		t.Fatal("cancelled sleep should return an error")
	}
	if err := nativeSleepContext(context.Background(), 0); err != nil {
		t.Fatal("zero delay should return nil")
	}
}
