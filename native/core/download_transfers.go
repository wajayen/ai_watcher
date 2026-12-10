package core

import (
	"context"
	"path/filepath"
	"sync"
)

type nativeTransferGate struct {
	mu                 sync.Mutex
	active, foreground int
	changed            chan struct{}
}

var nativeDownloadTransfers = nativeTransferGate{changed: make(chan struct{})}

func (gate *nativeTransferGate) notify() {
	close(gate.changed)
	gate.changed = make(chan struct{})
}

func (gate *nativeTransferGate) foregroundRequest() func() {
	gate.mu.Lock()
	gate.foreground++
	gate.notify()
	gate.mu.Unlock()
	return sync.OnceFunc(func() {
		gate.mu.Lock()
		gate.foreground--
		gate.notify()
		gate.mu.Unlock()
	})
}

func (gate *nativeTransferGate) acquire(ctx context.Context) (func(), error) {
	for {
		gate.mu.Lock()
		limit := 4
		if gate.foreground > 0 {
			limit = 1
		}
		if ctx.Err() != nil {
			gate.mu.Unlock()
			return nil, ctx.Err()
		}
		if gate.active < limit {
			gate.active++
			gate.mu.Unlock()
			return sync.OnceFunc(func() {
				gate.mu.Lock()
				gate.active--
				gate.notify()
				gate.mu.Unlock()
			}), nil
		}
		changed := gate.changed
		gate.mu.Unlock()
		select {
		case <-changed:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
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
					release, err := nativeDownloadTransfers.acquire(ctx)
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
