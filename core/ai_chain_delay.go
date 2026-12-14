package core

import (
	"context"
	"sync"
	"sync/atomic"
	"time"
)

type chainDelayBatch struct {
	cancel context.CancelFunc
	done   chan struct{}
}

var activeChainDelay atomic.Pointer[chainDelayBatch]

// Start and stop under configMu. Workers release their adapters without
// taking that lock, so a network change can drain them before rebuilding.
func stopChainDelay() {
	if batch := activeChainDelay.Load(); batch != nil {
		batch.cancel()
		<-batch.done
	}
}

func handleTestAIChainDelay(params *AIChainParams) ([]int32, error) {
	return params.testDelays(probeAIPath)
}

func (p *AIChainParams) testDelays(probe chainProbe) ([]int32, error) {
	if p == nil || !p.valid() {
		return nil, errChainBlocked
	}
	// At most eight fronts in two waves, with a little setup allowance.
	ctx, cancel := context.WithTimeout(context.Background(), 2*aiChainTimeout+time.Second)
	defer cancel()
	batch := &chainDelayBatch{cancel: cancel, done: make(chan struct{})}
	configMu.Lock()
	started := ctx.Err() == nil && isRunning.Load() && activeChainDelay.CompareAndSwap(nil, batch)
	configMu.Unlock()
	if !started {
		return nil, errChainBlocked
	}
	defer close(batch.done)
	defer activeChainDelay.Store(nil)

	delays := make([]int32, len(p.Fronts))
	limit := make(slots, 4)
	var workers sync.WaitGroup
	for i := range p.Fronts {
		if !limit.acquire(ctx) {
			break
		}
		workers.Go(func() {
			defer limit.release()
			delays[i] = p.pathDelay(ctx, i, probe)
		})
	}
	workers.Wait()
	if ctx.Err() != nil {
		return nil, ctx.Err()
	}
	return delays, nil
}

func (p *AIChainParams) pathDelay(ctx context.Context, i int, probe chainProbe) (delay int32) {
	// A parser panic must neither crash the Core nor expose hop credentials.
	defer func() {
		if recover() != nil {
			delay = delayFailed
		}
	}()
	if ctx.Err() != nil {
		return delayFailed
	}
	path := p.openPath(ctx, i)
	if path == nil {
		return delayFailed
	}
	defer path.close()
	probeCtx, cancel := context.WithTimeout(path.ctx, aiChainTimeout)
	defer cancel()
	start := time.Now()
	if probe(probeCtx, path.exit) && probeCtx.Err() == nil {
		return int32(max(1, time.Since(start).Milliseconds()))
	}
	return delayValue(0, probeCtx.Err() == context.DeadlineExceeded)
}
