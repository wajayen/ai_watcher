package core

import (
	"context"
	"path/filepath"
	"sync"
	"time"
)

type nativeTransferWaiter struct {
	owner   string
	ctx     context.Context
	ready   chan struct{}
	started time.Time
	granted bool
}

type nativeTransferGate struct {
	mu                  sync.Mutex
	active, foreground  int
	queues              map[string][]*nativeTransferWaiter
	owners              []string
	graceUntil          time.Time
	graceTimer          *time.Timer
	admitted, cancelled uint64
	waitTotal, waitMax  time.Duration
}

var nativeDownloadTransfers nativeTransferGate

func (gate *nativeTransferGate) armGraceLocked() {
	if gate.graceTimer != nil {
		return
	}
	delay := time.Until(gate.graceUntil)
	if delay <= 0 {
		return
	}
	gate.graceTimer = time.AfterFunc(delay, func() {
		gate.mu.Lock()
		defer gate.mu.Unlock()
		gate.graceTimer = nil
		gate.armGraceLocked()
		gate.dispatchLocked()
	})
}

func (gate *nativeTransferGate) foregroundRequest() func() {
	gate.mu.Lock()
	gate.foreground++
	gate.mu.Unlock()
	return sync.OnceFunc(func() {
		gate.mu.Lock()
		defer gate.mu.Unlock()
		gate.foreground--
		gate.graceUntil = time.Now().Add(3 * time.Second)
		gate.armGraceLocked()
		gate.dispatchLocked()
	})
}

func (gate *nativeTransferGate) dispatchLocked() {
	limit := 4
	if gate.foreground > 0 || time.Now().Before(gate.graceUntil) {
		limit = 1
	}
	for gate.active < limit && len(gate.owners) > 0 {
		owner := gate.owners[0]
		gate.owners = gate.owners[1:]
		queue := gate.queues[owner]
		waiter := queue[0]
		queue = queue[1:]
		if len(queue) == 0 {
			delete(gate.queues, owner)
		} else {
			gate.queues[owner] = queue
			gate.owners = append(gate.owners, owner)
		}
		if waiter.ctx.Err() != nil {
			continue
		}
		waiter.granted = true
		gate.active++
		gate.admitted++
		waited := time.Since(waiter.started)
		gate.waitTotal += waited
		gate.waitMax = max(gate.waitMax, waited)
		close(waiter.ready)
	}
}

func (gate *nativeTransferGate) removeLocked(waiter *nativeTransferWaiter) {
	queue := gate.queues[waiter.owner]
	for index, candidate := range queue {
		if candidate == waiter {
			queue = append(queue[:index], queue[index+1:]...)
			break
		}
	}
	if len(queue) > 0 {
		gate.queues[waiter.owner] = queue
		return
	}
	delete(gate.queues, waiter.owner)
	for index, owner := range gate.owners {
		if owner == waiter.owner {
			gate.owners = append(gate.owners[:index], gate.owners[index+1:]...)
			break
		}
	}
}

func (gate *nativeTransferGate) acquire(ctx context.Context, owner string) (func(), error) {
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	waiter := &nativeTransferWaiter{owner: owner, ctx: ctx, ready: make(chan struct{}), started: time.Now()}
	gate.mu.Lock()
	if gate.queues == nil {
		gate.queues = make(map[string][]*nativeTransferWaiter)
	}
	if len(gate.queues[owner]) == 0 {
		gate.owners = append(gate.owners, owner)
	}
	gate.queues[owner] = append(gate.queues[owner], waiter)
	gate.dispatchLocked()
	gate.mu.Unlock()
	select {
	case <-waiter.ready:
	case <-ctx.Done():
	}
	gate.mu.Lock()
	if err := ctx.Err(); err != nil {
		gate.cancelled++
		if waiter.granted {
			gate.active--
		} else {
			gate.removeLocked(waiter)
		}
		gate.dispatchLocked()
		gate.mu.Unlock()
		return nil, err
	}
	gate.mu.Unlock()
	return sync.OnceFunc(func() {
		gate.mu.Lock()
		defer gate.mu.Unlock()
		gate.active--
		gate.dispatchLocked()
	}), nil
}

func (gate *nativeTransferGate) snapshot() map[string]any {
	gate.mu.Lock()
	defer gate.mu.Unlock()
	queued := 0
	oldest := time.Duration(0)
	for _, queue := range gate.queues {
		queued += len(queue)
		for _, waiter := range queue {
			oldest = max(oldest, time.Since(waiter.started))
		}
	}
	return map[string]any{
		"active": gate.active, "queued": queued, "waitingJobs": len(gate.owners),
		"foregroundRequests": gate.foreground, "protectionRemainingMs": max(int64(0), time.Until(gate.graceUntil).Milliseconds()),
		"admitted": gate.admitted, "cancelledWhileWaiting": gate.cancelled,
		"totalWaitMs": gate.waitTotal.Milliseconds(), "maxAdmissionWaitMs": gate.waitMax.Milliseconds(),
		"oldestQueuedWaitMs": oldest.Milliseconds(), "policy": "round_robin_per_job",
	}
}

func (manager *nativeDownloads) downloadAssets(parent context.Context, job nativeDownloadJob, media providerMedia, bundle nativeDownloadBundle, hls bool) (int64, error) {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	var workers sync.WaitGroup
	var first sync.Once
	var failure error
	var progressMu sync.Mutex
	bytes := make([]int64, len(bundle.assets))
	fractions := make([]float64, len(bundle.assets))
	var received int64
	var fraction float64
	update := func(index int, size, total int64, complete bool) {
		progressMu.Lock()
		defer progressMu.Unlock()
		value := 0.0
		if total > 0 {
			value = min(1, float64(size)/float64(total))
		}
		if complete {
			value = 1
		}
		received += size - bytes[index]
		fraction += value - fractions[index]
		bytes[index], fractions[index] = size, value
		overall, knownTotal := value, total
		if hls {
			overall, knownTotal = fraction/float64(len(bundle.assets)), 0
		}
		manager.progress(job.ID, received, knownTotal, min(.99, overall))
	}
	tasks := make(chan int)
	count := 1
	if hls {
		count = min(3, len(bundle.assets))
	}
	for range count {
		workers.Add(1)
		go func() {
			defer workers.Done()
			for index := range tasks {
				asset := bundle.assets[index]
				transfer := func() error {
					if err := ctx.Err(); err != nil {
						return err
					}
					target := filepath.Join(manager.jobDirectory(job), asset.name)
					if asset.data != nil {
						if err := nativeDownloadWrite(target, asset.data); err != nil {
							return err
						}
						update(index, int64(len(asset.data)), 0, true)
						return nil
					}
					release, err := nativeDownloadTransfers.acquire(ctx, job.ID)
					if err != nil {
						return err
					}
					defer release()
					size, err := manager.downloadFile(ctx, asset.address, media.Referer, target, asset.key,
						func(size, total int64) { update(index, size, total, false) })
					if err == nil {
						update(index, size, size, true)
					}
					return err
				}
				if err := transfer(); err != nil {
					first.Do(func() { failure = err; cancel() })
					return
				}
			}
		}()
	}
dispatch:
	for index := range bundle.assets {
		select {
		case tasks <- index:
		case <-ctx.Done():
			break dispatch
		}
	}
	close(tasks)
	workers.Wait()
	if failure != nil {
		return received, failure
	}
	return received, parent.Err()
}
