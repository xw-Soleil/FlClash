package core

import (
	"net/netip"
	"slices"
	"testing"

	LC "github.com/metacubex/mihomo/listener/config"
)

func TestNetworkSnapshot(t *testing.T) {
	active := LC.Tun{
		Enable:       true,
		Device:       "utun123",
		DNSMode:      "native",
		Inet4Address: []netip.Prefix{netip.MustParsePrefix("198.19.1.1/24")},
		Inet6Address: []netip.Prefix{netip.MustParsePrefix("fd00::1/64")},
	}
	got := networkSnapshot(active, true)
	if !got.Tun || !got.IPv6Off || got.Device != active.Device ||
		!slices.Equal(got.Resolvers, []string{"198.19.1.2", "fd00::2"}) {
		t.Fatalf("active TUN: %+v", got)
	}
	active.DNSMode = "disabled"
	if got = networkSnapshot(active, false); got.IPv6Off || len(got.Resolvers) != 0 {
		t.Fatalf("system DNS: %+v", got)
	}
	active.DNSMode = "native"
	active.Enable = false
	if got = networkSnapshot(active, true); got.Tun || got.Device != "" || len(got.Resolvers) != 0 {
		t.Fatalf("disabled TUN: %+v", got)
	}
}
