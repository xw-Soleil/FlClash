package core

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/metacubex/mihomo/common/buf"
	"github.com/metacubex/mihomo/constant"
)

func TestAIChainTunIdentity(t *testing.T) {
	ip := netip.MustParseAddr("198.18.0.1")
	addrs := []net.Addr{&net.IPNet{IP: net.ParseIP(ip.String()), Mask: net.CIDRMask(32, 32)}}
	up := net.FlagUp | net.FlagPointToPoint
	if !matchesTun(up, addrs, ip) || matchesTun(up, nil, ip) || matchesTun(up, addrs, ip.Next()) ||
		matchesTun(net.FlagUp, addrs, ip) || matchesTun(net.FlagPointToPoint, addrs, ip) {
		t.Fatal("expected a live point-to-point interface with the configured local IPv4")
	}
}

func TestAIChainLostLinkAndWakeRequireFreshProbe(t *testing.T) {
	node := func(port int) map[string]any {
		return map[string]any{"name": "test", "type": "http", "server": "127.0.0.1", "port": port}
	}
	chain := chainFor(chainConfig(t, &AIChainParams{
		Fronts: []map[string]any{node(25301)}, Exit: node(25303),
	}))
	wasRunning := isRunning.Swap(true)
	defer isRunning.Store(wasRunning)
	synctest.Test(t, func(t *testing.T) {
		var up atomic.Bool
		approve := make(chan struct{})
		probes := make(chan context.Context, 4)
		chain.probe = func(ctx context.Context, _ constant.Proxy) bool {
			probes <- ctx
			select {
			case <-approve:
			case <-ctx.Done():
			}
			return true
		}
		chain.sync(true, up.Load)
		defer chain.stop()
		tick := func() {
			time.Sleep(linkInterval)
			synctest.Wait()
		}
		blocked := func() {
			t.Helper()
			if chain.Now() != "REJECT" || chain.routeKey() != "REJECT" {
				t.Fatal("unverified path advertised")
			}
			if _, err := chain.DialContext(t.Context(), &constant.Metadata{NetWork: constant.TCP}); !errors.Is(err, errChainBlocked) {
				t.Fatal("dial allowed before revalidation")
			}
		}
		allow := func() {
			t.Helper()
			blocked()
			if len(probes) != 1 {
				t.Fatalf("expected one fresh probe, got %d", len(probes))
			}
			<-probes
			approve <- struct{}{}
			synctest.Wait()
			if chain.Now() != "AI#1" {
				t.Fatal("verified path unavailable")
			}
		}
		tick()
		blocked()
		if len(probes) != 0 {
			t.Fatal("probing without TUN")
		}
		up.Store(true)
		tick()
		allow()
		for _, delta := range []time.Duration{-linkMaxAge, time.Minute} {
			chain.mu.Lock()
			old := &chainConn{chain: chain, path: chain.active}
			chain.mu.Unlock()
			stamp := time.Now().Round(0).Add(delta)
			chain.linkCheck.Store(&stamp)
			blocked()
			if _, err := old.Write([]byte("stale")); !errors.Is(err, errChainBlocked) {
				t.Fatal("stream allowed writes before wake check")
			}
			if err := old.WriteBuffer(buf.New()); !errors.Is(err, errChainBlocked) {
				t.Fatal("buffered stream allowed writes before wake check")
			}
			tick()
			if old.path.ctx.Err() == nil {
				t.Fatal("stale dial context survived a clock discontinuity")
			}
			allow()
			if _, err := old.Write([]byte("retired")); !errors.Is(err, errChainBlocked) {
				t.Fatal("retired stream reopened after revalidation")
			}
		}
		up.Store(false)
		tick()
		blocked()
		up.Store(true)
		tick()
		probe := <-probes
		up.Store(false)
		tick()
		if probe.Err() == nil {
			t.Fatal("probe survived TUN loss")
		}
		blocked()
		up.Store(true)
		tick()
		allow()
	})
}
