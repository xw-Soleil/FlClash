package core

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/http/httptest"
	"slices"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/metacubex/mihomo/constant"
)

func TestAIChainDelayUsesEachFrontWithOnlyTheFixedExit(t *testing.T) {
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	var hits atomic.Int32
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead || r.URL.Path != "/generate_204" {
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
		}
		hits.Add(1)
		w.WriteHeader(http.StatusNoContent)
	}))
	t.Cleanup(target.Close)
	dest := target.Listener.Addr().String()
	tlsConfig := target.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	tlsConfig.ServerName, _, _ = net.SplitHostPort(dest)
	probe := func(ctx context.Context, proxy constant.Proxy) bool {
		return probeChain204(ctx, proxy, dest, tlsConfig.Clone())
	}
	exit := newChainHop(t, dest, dest)
	first, second := newChainHop(t, exit.addr, exit.addr), newChainHop(t, exit.addr, exit.addr)
	params := &AIChainParams{Fronts: []map[string]any{first.node, second.node}, Exit: exit.node}
	first.fail.Store(true)
	delays, err := params.testDelays(probe)
	if err != nil || len(delays) != 2 || delays[0] != delayFailed || delays[1] <= 0 {
		t.Fatalf("expected failure then success for same-named fronts, got %v %v", delays, err)
	}
	if first.hits.Load() != 1 || second.hits.Load() != 1 || exit.hits.Load() != 1 || hits.Load() != 1 {
		t.Fatal("did not use exactly the requested two-hop routes")
	}
	first.fail.Store(false)
	exit.fail.Store(true)
	delays, err = params.testDelays(probe)
	if err != nil || !slices.Equal(delays, []int32{delayFailed, delayFailed}) ||
		first.hits.Load() != 2 || second.hits.Load() != 2 || exit.hits.Load() != 3 || hits.Load() != 1 {
		t.Fatalf("unexpected route with failed exit: %v %v", delays, err)
	}
}

func TestAIChainDelayBudgetAndCancellation(t *testing.T) {
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	node := func(port int) map[string]any {
		return map[string]any{"type": "http", "name": "proxy", "server": "127.0.0.1", "port": port}
	}
	params := &AIChainParams{Exit: node(25000)}
	for i := range 8 {
		params.Fronts = append(params.Fronts, node(25001+i))
	}
	synctest.Test(t, func(t *testing.T) {
		var started atomic.Int32
		block := func(ctx context.Context, _ constant.Proxy) bool {
			started.Add(1)
			<-ctx.Done()
			return false
		}
		start := time.Now()
		delays, err := params.testDelays(block)
		if err != nil || len(delays) != 8 || started.Load() != 8 || time.Since(start) != 2*aiChainTimeout {
			t.Fatalf("expected two waves of four probes, got %v %v after %v", delays, err, time.Since(start))
		}
		for _, delay := range delays {
			if delay != delayTimedOut {
				t.Fatalf("expected timeout per front, got %v", delays)
			}
		}
		started.Store(0)
		done := make(chan error, 1)
		go func() { _, err := params.testDelays(block); done <- err }()
		synctest.Wait()
		if _, err := params.testDelays(block); !errors.Is(err, errChainBlocked) {
			t.Error("overlapping batches accepted")
		}
		configMu.Lock()
		setRunning(false)
		configMu.Unlock()
		if !errors.Is(<-done, context.Canceled) || started.Load() != 4 || activeChainDelay.Load() != nil {
			t.Fatal("stop did not drain active probes and discard queued ones")
		}
		if _, err := params.testDelays(block); !errors.Is(err, errChainBlocked) {
			t.Error("accepted delay test with stopped core")
		}
	})
}

func TestAIChainDelayKeepsLivePath(t *testing.T) {
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	params := &AIChainParams{
		Fronts: []map[string]any{{"type": "http", "name": "front", "server": "127.0.0.1", "port": 25200}},
		Exit:   map[string]any{"type": "http", "name": "exit", "server": "127.0.0.1", "port": 25201},
	}
	previous := currentConfig
	currentConfig = chainConfig(t, params)
	defer func() { currentConfig = previous }()
	chain := chainFor(currentConfig)
	synctest.Test(t, func(t *testing.T) {
		chain.probe = func(context.Context, constant.Proxy) bool { return true }
		chain.sync(true, nil)
		defer chain.stop()
		synctest.Wait()
		live := chain.active
		if live == nil {
			t.Fatal("expected live chain")
		}
		delays, err := params.testDelays(func(_ context.Context, exit constant.Proxy) bool {
			if exit == live.exit {
				t.Error("reused the active exit adapter")
			}
			time.Sleep(243 * time.Millisecond)
			return true
		})
		if err != nil || !slices.Equal(delays, []int32{243}) || chain.active != live || live.ctx.Err() != nil {
			t.Fatalf("delay test disturbed the live gate or returned the wrong latency: %v %v", delays, err)
		}
	})
}

func TestAIChainDelayRejectsUnsafeDraft(t *testing.T) {
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	call := MethodCall{Method: proxyTestAIChainDelayMethod, Arguments: json.RawMessage(`{
		"fronts":[{"name":"f","type":"http","server":"127.0.0.1","port":25100}],
		"exit":{"name":"e","type":"http","server":"127.0.0.1","port":25101,"password":"private","dialer-proxy":"DIRECT"}
	}`)}
	var response MethodResponse
	if err := json.Unmarshal(handleMethodCall(&call), &response); err != nil || response.Error == nil ||
		response.Error.Message != errChainBlocked.Error() || response.Result != nil {
		t.Fatal("invalid draft should produce a generic error only")
	}
}
