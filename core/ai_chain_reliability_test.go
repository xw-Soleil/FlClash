package core

import (
	"bufio"
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

type delayedChainExit struct {
	constant.Proxy
	started chan struct{}
	release chan struct{}
}

func (d *delayedChainExit) DialContext(ctx context.Context, _ *constant.Metadata) (constant.Conn, error) {
	close(d.started)
	<-ctx.Done()
	<-d.release
	return nil, ctx.Err()
}

func TestAIChainStopWaitsForDialCleanup(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ctx, cancel := context.WithCancel(t.Context())
		exit := &delayedChainExit{started: make(chan struct{}), release: make(chan struct{})}
		path := &chainPath{ctx: ctx, cancel: cancel, exit: exit}
		chain := &aiChain{active: path, cancel: cancel}
		result := make(chan error, 1)
		go func() {
			_, err := chain.DialContext(t.Context(), &constant.Metadata{NetWork: constant.TCP})
			result <- err
		}()
		<-exit.started
		stopped := make(chan struct{})
		go func() { chain.stop(); close(stopped) }()
		synctest.Wait()
		select {
		case <-stopped:
			t.Error("stop returned while a dial still uses the old path")
		default:
		}
		if chain.Now() != "REJECT" {
			t.Error("old path still advertised during shutdown")
		}
		close(exit.release)
		<-stopped
		if !errors.Is(<-result, errChainBlocked) {
			t.Error("cancelled dial was allowed")
		}
	})
}

func TestAIChainPeriodicRecheckAndRecovery(t *testing.T) {
	node := func(port int) map[string]any {
		return map[string]any{"name": "test", "type": "http", "server": "127.0.0.1", "port": port}
	}
	chain := chainFor(chainConfig(t, &AIChainParams{
		Fronts: []map[string]any{node(25301), node(25302)}, Exit: node(25303),
	}))
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	synctest.Test(t, func(t *testing.T) {
		results := []bool{true, false, true, false, false, true}
		var probes atomic.Int32
		chain.probe = func(_ context.Context, _ constant.Proxy) bool {
			n := int(probes.Add(1))
			if n > len(results) {
				t.Error("unexpected probe")
				return false
			}
			return results[n-1]
		}
		chain.sync(true, nil)
		defer chain.stop()
		expect := func(advance time.Duration, want string, n int) {
			t.Helper()
			time.Sleep(advance)
			synctest.Wait()
			if got := int(probes.Load()); chain.Now() != want || got != n {
				t.Fatalf("got %s after %d probes, want %s after %d", chain.Now(), got, want, n)
			}
		}
		expect(0, "AI#1", 1)
		expect(aiChainInterval, "AI#2", 3)
		expect(aiChainInterval, "REJECT", 4)
		if _, err := chain.DialContext(t.Context(), &constant.Metadata{NetWork: constant.TCP}); !errors.Is(err, errChainBlocked) {
			t.Fatal("request accepted before recovery probe")
		}
		expect(aiChainInterval, "AI#2", 6)
		chain.sync(false, nil)
		expect(2*aiChainInterval, "REJECT", 6)
	})
}

func TestAIChainSameNamedFrontsAndLongLivedStreams(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	defer cancel()
	disconnected := make(chan string, 2)
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method == http.MethodHead && r.URL.Path == "/generate_204" {
			w.WriteHeader(http.StatusNoContent)
			return
		}
		_, _ = io.WriteString(w, "active\n")
		w.(http.Flusher).Flush()
		select {
		case <-r.Context().Done():
			disconnected <- r.URL.Path
		case <-ctx.Done():
		}
	}))
	t.Cleanup(target.Close)
	dest := target.Listener.Addr().String()
	exit := newChainHop(t, dest, dest)
	first, second := newChainHop(t, exit.addr, exit.addr), newChainHop(t, exit.addr, exit.addr)
	cfg := chainConfig(t, &AIChainParams{Fronts: []map[string]any{first.node, second.node}, Exit: exit.node})
	keepTunnel(t)
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	chain := chainFor(cfg)
	gate := cfg.Proxies[aiGroupName]
	tlsConfig := target.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	tlsConfig.ServerName, _, _ = net.SplitHostPort(dest)
	chain.probe = func(ctx context.Context, proxy constant.Proxy) bool {
		return probeChain204(ctx, proxy, dest, tlsConfig.Clone())
	}
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	chain.sync(true, nil)
	defer chain.stop()
	dial := func() (constant.Conn, error) {
		m, err := probeMetadata(dest)
		if err != nil {
			t.Fatal(err)
		}
		return gate.DialContext(ctx, m)
	}
	open := func(want string) string {
		t.Helper()
		for chain.Now() != want {
			select {
			case <-ctx.Done():
				t.Fatalf("waiting for %s: %v", want, ctx.Err())
			case <-time.After(time.Millisecond):
			}
		}
		conn, err := dial()
		if err != nil {
			t.Fatal(err)
		}
		deadline, _ := ctx.Deadline()
		_ = conn.SetDeadline(deadline)
		client := tls.Client(conn, tlsConfig.Clone())
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, "https://"+dest, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.URL.Path = "/" + want
		if err = req.Write(client); err != nil {
			t.Fatal(err)
		}
		response, err := http.ReadResponse(bufio.NewReader(client), req)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = response.Body.Close() })
		b := make([]byte, len("active\n"))
		if _, err = io.ReadFull(response.Body, b); err != nil || string(b) != "active\n" {
			t.Fatalf("stream to receiver: %v, %q", err, b)
		}
		hit := exitOfChains(conn.Chains())
		if hit != exitThrough(gate, nil) {
			t.Fatal("route recorded for another path")
		}
		return hit
	}
	fail := func(hop *chainHopServer, want string) {
		t.Helper()
		hop.fail.Store(true)
		if _, err := dial(); !errors.Is(err, errChainBlocked) {
			t.Fatalf("broken hop: %v", err)
		}
		select {
		case got := <-disconnected:
			if got != "/"+want {
				t.Fatalf("wrong dropped stream: %q", got)
			}
		case <-ctx.Done():
			t.Fatalf("receiver kept old stream after %s failed", want)
		}
	}
	old := open("AI#1")
	fail(first, "AI#1")
	next := open("AI#2")
	if old == next {
		t.Error("stale probe remained valid across same-named fronts from different subscriptions")
	}
	fail(exit, "AI#2")
	if chain.Now() != "REJECT" {
		t.Fatal("failed exit remained available")
	}
	if _, err := dial(); !errors.Is(err, errChainBlocked) {
		t.Fatal("requests accepted after both hops failed")
	}
	if first.hits.Load() != 3 || second.hits.Load() != 3 || exit.hits.Load() != 5 {
		t.Fatalf("unexpected hop counts: %d, %d, %d", first.hits.Load(), second.hits.Load(), exit.hits.Load())
	}
}
