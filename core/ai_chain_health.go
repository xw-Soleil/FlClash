package core

import (
	"context"
	"net"
	"net/netip"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"

	LC "github.com/metacubex/mihomo/listener/config"
)

const (
	linkInterval = time.Second
	linkMaxAge   = 5 * linkInterval
)

func chainLinkCheck(active LC.Tun) func() bool {
	if runtime.GOOS != "darwin" {
		return nil
	}
	device := active.Device
	_, err := strconv.ParseUint(strings.TrimPrefix(device, "utun"), 10, 32)
	if err != nil || !strings.HasPrefix(device, "utun") || len(active.Inet4Address) == 0 {
		return func() bool { return false }
	}
	expected := active.Inet4Address[0].Addr()
	index := 0
	return func() bool {
		iface, err := net.InterfaceByName(device)
		if err != nil || (index != 0 && iface.Index != index) {
			return false
		}
		addresses, err := iface.Addrs()
		if err != nil || !matchesTun(iface.Flags, addresses, expected) {
			return false
		}
		index = iface.Index
		return true
	}
}

func matchesTun(flags net.Flags, addresses []net.Addr, expected netip.Addr) bool {
	const required = net.FlagUp | net.FlagPointToPoint
	if flags&required != required || !expected.Is4() {
		return false
	}
	for _, address := range addresses {
		if network, ok := address.(*net.IPNet); ok && network.IP.Equal(expected.AsSlice()) {
			return true
		}
	}
	return false
}

// Use wall time here. A monotonic timer can pause while a Mac is asleep.
func (c *aiChain) linkFresh() bool {
	last := c.linkCheck.Load()
	if last == nil {
		return true
	}
	age := time.Now().Round(0).Sub(*last)
	return age >= 0 && age < linkMaxAge
}

func (c *aiChain) usableLocked() bool {
	return c.active != nil && c.active.ctx.Err() == nil && c.linkFresh()
}

func (c *aiChain) watchLink(ctx context.Context, check func() bool) {
	ticker := time.NewTicker(linkInterval)
	defer ticker.Stop()
	var worker sync.WaitGroup
	var cancel context.CancelFunc
	stop := func() {
		if cancel != nil {
			cancel()
			worker.Wait()
			cancel = nil
		}
	}
	defer stop()
	for ctx.Err() == nil {
		ready := check()
		if !ready || !c.linkFresh() {
			c.linkCheck.Store(&time.Time{})
			stop()
		}
		if ready && ctx.Err() == nil {
			now := time.Now().Round(0)
			c.linkCheck.Store(&now)
			if cancel == nil {
				child, end := context.WithCancel(ctx)
				cancel = end
				worker.Go(func() { c.monitor(child) })
			}
		}
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
		}
	}
}
