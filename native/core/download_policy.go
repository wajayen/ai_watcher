package core

import (
	"context"
	"errors"
	"net"
	"runtime"
	"strconv"
	"syscall"
	"time"
)

type nativeDownloadEnvironment struct {
	NetworkKnown  bool `json:"networkKnown"`
	Connected     bool `json:"connected"`
	Metered       bool `json:"metered"`
	ChargingKnown bool `json:"chargingKnown"`
	Charging      bool `json:"charging"`
	observed      time.Time
}

type nativeDownloadPolicySnapshot struct {
	input       nativeDownloadEnvironment
	root        string
	environment nativeDownloadEnvironment
	free        int64
	observed    time.Time
}

type nativeDownloadFailure struct {
	code       string
	retryable  bool
	retryAfter time.Duration
	message    string
}

func (failure *nativeDownloadFailure) Error() string { return failure.message }

func nativeDownloadRetry(err error) (string, bool, time.Duration) {
	if errors.Is(err, syscall.ENOSPC) {
		return "storage_low", false, 0
	}
	var failure *nativeDownloadFailure
	if errors.As(err, &failure) {
		return failure.code, failure.retryable, failure.retryAfter
	}
	var network net.Error
	if errors.As(err, &network) || errors.Is(err, context.DeadlineExceeded) {
		return "network", true, 0
	}
	var backoff *requestBackoff
	if errors.As(err, &backoff) && backoff.status == 429 {
		return "rate_limit", true, time.Until(backoff.until)
	}
	return "permanent", false, 0
}

type nativeDownloadChunk struct {
	at    time.Time
	bytes int64
}

const (
	nativeSlowSpeedThreshold = 24 * 1024
	nativeSlowWindowChunks   = 10
)

func nativeSlowSpeedDetected(chunks []nativeDownloadChunk) bool {
	if len(chunks) < nativeSlowWindowChunks {
		return false
	}
	span := chunks[len(chunks)-1].at.Sub(chunks[0].at)
	if span <= 0 {
		return false
	}
	var total int64
	for _, chunk := range chunks {
		total += chunk.bytes
	}
	return total*int64(time.Second)/int64(span) < nativeSlowSpeedThreshold
}

func nativeSleepContext(ctx context.Context, delay time.Duration) error {
	if delay <= 0 {
		return nil
	}
	timer := time.NewTimer(delay)
	defer timer.Stop()
	select {
	case <-timer.C:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func nativeDownloadRetryDelay(header string) time.Duration {
	if seconds, err := strconv.Atoi(header); err == nil && seconds > 0 {
		return min(time.Duration(seconds)*time.Second, 5*time.Minute)
	}
	return 0
}

func downloadWaitingLabel(reason string) string {
	switch reason {
	case "network":
		return "等待網路恢復"
	case "metered":
		return "等待非計量網路"
	case "charging":
		return "等待接上電源"
	case "storage":
		return "等待釋出儲存空間"
	case "slow":
		return "等待高速連線"
	case "retry":
		return "等待自動重試"
	default:
		return "等待下載條件資訊"
	}
}

func (manager *nativeDownloads) waitingReason(job *nativeDownloadRecord, now time.Time) string {
	if job.RetryAt > now.UnixMilli() {
		return "retry"
	}
	snapshot := manager.policySnapshot
	if snapshot.root != manager.root || snapshot.observed.IsZero() || now.Sub(snapshot.observed) > 10*time.Second || !nativeDownloadEnvironmentEqual(snapshot.input, manager.environment) {
		return "conditions"
	}
	environment := snapshot.environment
	environment.observed = manager.environment.observed
	if runtime.GOOS == "android" && now.Sub(environment.observed) > 30*time.Second {
		environment.NetworkKnown = false
		environment.ChargingKnown = false
	}
	if environment.NetworkKnown && !environment.Connected {
		return "network"
	}
	if manager.onlyUnmetered {
		if !environment.NetworkKnown {
			return "conditions"
		}
		if environment.Metered {
			return "metered"
		}
	}
	if manager.onlyCharging {
		if !environment.ChargingKnown {
			return "conditions"
		}
		if !environment.Charging {
			return "charging"
		}
	}
	minimum := int64(manager.minFreeMiB) * 1024 * 1024
	if job.StopReason == "storage" {
		minimum = max(minimum+32*1024*1024, 32*1024*1024)
	}
	if minimum > 0 {
		free := snapshot.free
		if free >= 0 && free < minimum {
			return "storage"
		}
		if free < 0 && job.StopReason == "storage" {
			return "storage"
		}
	}
	return ""
}

func (manager *nativeDownloads) applyDownloadPolicyLocked() {
	now := time.Now()
	for id, job := range manager.jobs {
		if !nativeDownloadAvailable(job.nativeDownloadJob) || (job.State != "queued" && job.State != "downloading" && job.State != "waiting") {
			continue
		}
		reason := manager.waitingReason(job, now)
		if reason != "" {
			if job.State != "waiting" || job.StopReason != reason {
				job.State, job.StopReason = "waiting", reason
				manager.policyDirty = true
			}
			if cancel := manager.active[id]; cancel != nil {
				cancel()
			}
		} else if job.State == "waiting" {
			job.State, job.StopReason, job.Error, job.ErrorCode, job.RetryAt = "queued", "", "", "", 0
			manager.policyDirty = true
		}
	}
}

func (manager *nativeDownloads) requestPolicyRefresh() {
	select {
	case manager.policyWake <- struct{}{}:
	default:
	}
}

func (manager *nativeDownloads) refreshDownloadPolicy() {
	manager.mu.Lock()
	if manager.closed {
		manager.mu.Unlock()
		return
	}
	root, environment := manager.root, manager.environment
	manager.mu.Unlock()
	snapshot := nativeDownloadPolicySnapshot{input: environment, root: root, environment: nativePlatformDownloadEnvironment(environment), free: nativeFreeSpace(root), observed: time.Now()}
	manager.mu.Lock()
	defer manager.mu.Unlock()
	if manager.closed || manager.root != root || !nativeDownloadEnvironmentEqual(manager.environment, environment) {
		return
	}
	manager.policySnapshot = snapshot
	manager.scheduleLocked()
}

func (manager *nativeDownloads) watchDownloadPolicy() {
	ticker := time.NewTicker(5 * time.Second)
	defer ticker.Stop()
	manager.refreshDownloadPolicy()
	for {
		select {
		case <-manager.policyStop:
			return
		case <-manager.policyWake:
			manager.refreshDownloadPolicy()
		case <-ticker.C:
			manager.refreshDownloadPolicy()
		}
	}
}

func (engine *nativeEngine) updateDownloadEnvironment(environment nativeDownloadEnvironment) bool {
	environment.observed = time.Now()
	manager := engine.downloads
	manager.mu.Lock()
	manager.environment = environment
	manager.requestPolicyRefresh()
	manager.scheduleLocked()
	manager.mu.Unlock()
	return true
}

func nativeDownloadEnvironmentEqual(left, right nativeDownloadEnvironment) bool {
	left.observed, right.observed = time.Time{}, time.Time{}
	return left == right
}
