package core

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"maps"
	"net"
	"net/http"
	"net/http/httptest"
	"net/netip"
	"net/url"
	"os"
	"path/filepath"
	"slices"
	"sync/atomic"
	"testing"
	"time"

	"github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/listener"
	LC "github.com/metacubex/mihomo/listener/config"
	"github.com/metacubex/mihomo/tunnel"
)

type chainHopServer struct {
	node map[string]any
	addr string
	fail atomic.Bool
	hits atomic.Int32
}

func newChainHop(t *testing.T, onlyTarget, localTarget string) *chainHopServer {
	t.Helper()
	hop := &chainHopServer{}
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodConnect || r.Host != onlyTarget {
			t.Errorf("unexpected CONNECT %s %s, want %s", r.Method, r.Host, onlyTarget)
			w.WriteHeader(403)
			return
		}
		hop.hits.Add(1)
		if hop.fail.Load() {
			w.WriteHeader(502)
			return
		}
		dst, err := net.DialTimeout("tcp", localTarget, time.Second)
		if err != nil {
			t.Errorf("connect to local target: %v", err)
			w.WriteHeader(503)
			return
		}
		defer dst.Close()
		src, rw, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Errorf("hijack: %v", err)
			return
		}
		defer src.Close()
		_, _ = io.WriteString(src, "HTTP/1.1 200 Connection established\r\n\r\n")
		go func() {
			_, _ = io.Copy(dst, rw.Reader)
			_ = dst.Close()
		}()
		_, _ = io.Copy(src, dst)
	}))
	t.Cleanup(server.Close)
	hop.addr = server.Listener.Addr().String()
	host, port, _ := net.SplitHostPort(hop.addr)
	hop.node = map[string]any{"type": "http", "name": "same name", "server": host, "port": port}
	return hop
}

func chainConfig(t *testing.T, params *AIChainParams) *config.Config {
	t.Helper()
	raw := config.DefaultRawConfig()
	raw.Mode = tunnel.Direct
	raw.IPv6 = true
	raw.ExternalController = "127.0.0.1:0"
	raw.FindProcessMode = process.FindProcessOff
	raw.ProxyGroup = []map[string]any{{"name": aiGroupName, "type": "select", "proxies": []string{"REJECT"}, "empty-fallback": "REJECT"}}
	raw.Rule = []string{"DOMAIN-SUFFIX,example.com," + aiGroupName, "MATCH,DIRECT"}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if err = installAIChain(cfg, params); err != nil {
		t.Fatal(err)
	}
	return cfg
}

func TestAIChainClosesBeforeSwitchAndUsesBothHops(t *testing.T) {
	var responses atomic.Int32
	target := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodHead || r.URL.Path != "/generate_204" {
			t.Errorf("unexpected probe %s %s", r.Method, r.URL.Path)
		}
		responses.Add(1)
		w.WriteHeader(204)
	}))
	t.Cleanup(target.Close)
	dest := target.Listener.Addr().String()
	exit := newChainHop(t, dest, dest)
	exit.node["server"] = "private-landing.invalid"
	authority := "private-landing.invalid:" + exit.node["port"].(string)
	first, second := newChainHop(t, authority, exit.addr), newChainHop(t, authority, exit.addr)
	exit.node["name"] = "fixed egress"
	first.node["name"] = "first"
	second.node["name"] = "second"
	cfg := chainConfig(t, &AIChainParams{Fronts: []map[string]any{first.node, second.node}, Exit: exit.node})
	keepTunnel(t)
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	chain := chainFor(cfg)
	gate := cfg.Proxies[aiGroupName]
	probed := make(chan string)
	release := make(chan struct{})
	chain.probe = func(ctx context.Context, proxy constant.Proxy) bool {
		cfg := target.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
		cfg.ServerName, _, _ = net.SplitHostPort(dest)
		if !probeChain204(ctx, proxy, dest, cfg) {
			t.Error("dual-hop probe failed")
			return false
		}
		select {
		case probed <- proxy.Name():
		case <-ctx.Done():
			return false
		}
		select {
		case <-release:
			return true
		case <-ctx.Done():
			return false
		}
	}
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	done := make(chan struct{})
	go func() {
		defer close(done)
		chain.monitor(ctx)
	}()
	defer func() { cancel(); <-done }()
	dial := func() (constant.Conn, error) {
		m, err := probeMetadata(dest)
		if err != nil {
			t.Fatal(err)
		}
		return gate.DialContext(ctx, m)
	}
	blocked := func() {
		t.Helper()
		if chain.Now() != "REJECT" {
			t.Fatalf("unexpected path %s", chain.Now())
		}
		if _, err := dial(); !errors.Is(err, errChainBlocked) {
			t.Fatalf("expected blocked, got %v", err)
		}
	}
	permit := func(want string) {
		t.Helper()
		select {
		case got := <-probed:
			if got != "fixed egress" {
				t.Fatalf("unexpected exit %q", got)
			}
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
		blocked()
		select {
		case release <- struct{}{}:
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
		for chain.Now() != want {
			if ctx.Err() != nil {
				t.Fatal(ctx.Err())
			}
			time.Sleep(time.Millisecond)
		}
	}
	permit("AI#1")
	old, err := dial()
	if err != nil {
		t.Fatal(err)
	}
	defer old.Close()
	if !slices.Equal(old.Chains(), constant.Chain{"fixed egress", "first", aiGroupName}) {
		t.Fatalf("chains: %v", old.Chains())
	}
	if exitOfChains(old.Chains()) != exitThrough(gate, nil) {
		t.Fatal("probe and routed connection disagree on the chain")
	}
	dnsDialer := tunnel.NewDNSDialer(nil, gate, aiGroupName)
	stream, err := dnsDialer.DialContext(ctx, "tcp", dest)
	if err != nil {
		t.Fatal(err)
	}
	defer stream.Close()
	first.fail.Store(true)
	if _, err := dial(); !errors.Is(err, errChainBlocked) {
		t.Fatalf("failed front allowed: %v", err)
	}
	blocked()
	for _, conn := range []net.Conn{old, stream} {
		_ = conn.SetReadDeadline(time.Now().Add(time.Second))
		if _, err := conn.Read(make([]byte, 1)); err == nil || os.IsTimeout(err) {
			t.Fatalf("old stream remains open after switch: %v", err)
		}
	}
	permit("AI#2")
	if exitOfChains(old.Chains()) == exitThrough(gate, nil) {
		t.Fatal("stale probe remained valid after a switch")
	}
	if first.hits.Load() != 4 || second.hits.Load() != 1 || exit.hits.Load() != 4 || responses.Load() != 2 {
		t.Fatalf("unexpected first=%d second=%d exit=%d target=%d", first.hits.Load(), second.hits.Load(), exit.hits.Load(), responses.Load())
	}
	next, err := dial()
	if err != nil {
		t.Fatal(err)
	}
	defer next.Close()
	if !slices.Equal(next.Chains(), constant.Chain{"fixed egress", "second", aiGroupName}) {
		t.Fatalf("wrong standby route %v", next.Chains())
	}
	exit.fail.Store(true)
	if _, err := dial(); !errors.Is(err, errChainBlocked) {
		t.Fatalf("failed exit allowed: %v", err)
	}
	blocked()
	if _, err := dnsDialer.DialContext(ctx, "tcp", dest); !errors.Is(err, errChainBlocked) {
		t.Fatalf("DNS bypassed blocked gate: %v", err)
	}
	if first.hits.Load() != 4 || second.hits.Load() != 3 || exit.hits.Load() != 6 || responses.Load() != 2 {
		t.Fatal("connection bypassed pinned exit")
	}
}

func TestAIChainRejectsUDPAndUnverifiedPaths(t *testing.T) {
	keepTunnel(t)
	cfg := chainConfig(t, &AIChainParams{})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	tunnel.SetMode(cfg.General.Mode)
	if cfg.General.IPv6 || cfg.DNS.IPv6 || cfg.General.Mode != tunnel.Rule ||
		cfg.Controller.ExternalController != "" || cfg.General.FindProcessMode == process.FindProcessOff {
		t.Fatal("strict settings were not applied")
	}
	patchSelectGroup(map[string]string{aiGroupName: "DIRECT"})
	if _, err := selectableGroup(aiGroupName); err == nil {
		t.Fatal("guard group can be manually overridden")
	}
	for _, network := range []constant.NetWork{constant.UDP, constant.TCP} {
		metadata := &constant.Metadata{NetWork: network, Host: "www.example.com", DstPort: 443}
		out, err := tunnel.ResolveRoute(metadata)
		if err != nil || out != cfg.Proxies[aiGroupName] {
			t.Fatalf("%s fell through to %v, err=%v", network, out, err)
		}
		if network == constant.UDP {
			if _, err := out.ListenPacketContext(t.Context(), metadata); err == nil {
				t.Fatal("unexpected UDP dial")
			}
		} else if _, err := out.DialContext(t.Context(), metadata); !errors.Is(err, errChainBlocked) {
			t.Fatalf("unexpected TCP dial: %v", err)
		}
	}
	proxy := cfg.Proxies[aiGroupName]
	info, err := groupView(proxy)
	var group map[string]any
	if err != nil || json.Unmarshal(info, &group) != nil || group["now"] != "REJECT" || readChainPick() != "REJECT" {
		t.Fatalf("group not reported as blocked: %s %v", info, err)
	}
	metadata := &constant.Metadata{NetWork: constant.TCP, DstIP: netip.IPv6Loopback(), DstPort: 443}
	if _, err := proxy.DialContext(t.Context(), metadata); !errors.Is(err, errChainBlocked) {
		t.Fatalf("unexpected IPv6: %v", err)
	}
}

func readChainPick() string {
	picks, _ := readPicks()
	return picks[aiGroupName]
}

func TestAIChainMatchesAbsoluteAndSniffedNames(t *testing.T) {
	keepTunnel(t)
	cfg := chainConfig(t, &AIChainParams{})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	tunnel.SetMode(cfg.General.Mode)
	for _, test := range []struct{ host, sniff, want string }{
		{"EXAMPLE.COM", "", aiGroupName},
		{"api.Example.Com.", "", aiGroupName},
		{"example.com.", "ordinary.invalid", aiGroupName},
		{"ordinary.invalid", "Api.Example.COM.", aiGroupName},
		{"notexample.com", "example.com.invalid.", "DIRECT"},
	} {
		m := &constant.Metadata{NetWork: constant.TCP, DstPort: 443, Host: test.host, SniffHost: test.sniff}
		out, err := tunnel.ResolveRoute(m)
		if err != nil || out != cfg.Proxies[test.want] {
			t.Fatalf("route for %+v: %v %v", test, out, err)
		}
	}
	if rule := cfg.Rules[0].(constant.RuleWrapper); rule.HitCount() != 4 || rule.MissCount() != 1 {
		t.Fatal("lost rule statistics")
	}
}

type chainPacketSink struct {
	listenerAPI
	packet constant.PacketAdapter
}

func (s *chainPacketSink) HandleUDPPacket(packet constant.UDPPacket, metadata *constant.Metadata) {
	s.packet = constant.NewPacketAdapter(packet, metadata)
}

type chainTestPacket struct {
	src, replyAddr *net.UDPAddr
	reply          []byte
	dropped        bool
}

func (p *chainTestPacket) LocalAddr() net.Addr { return p.src }
func (p *chainTestPacket) Data() []byte        { return []byte("packet") }
func (p *chainTestPacket) Drop()               { p.dropped = true }
func (p *chainTestPacket) WriteBack(b []byte, addr net.Addr) (int, error) {
	p.reply, p.replyAddr = b, addr.(*net.UDPAddr)
	return len(b), nil
}

func TestAIChainUDPRematchesDestinationsOnSharedSocket(t *testing.T) {
	keepTunnel(t)
	cfg := chainConfig(t, &AIChainParams{})
	tunnel.UpdateProxies(cfg.Proxies, cfg.Providers)
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	tunnel.SetMode(cfg.General.Mode)
	sink := &chainPacketSink{}
	in := &chainIngress{listenerAPI: sink}
	src := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 53001}
	reply := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 2), Port: 443}
	routes := map[string]string{}
	send := func(kind constant.Type, host string, port uint16, want string) string {
		t.Helper()
		packet := &chainTestPacket{src: src}
		metadata := &constant.Metadata{
			Type: kind, NetWork: constant.UDP, SrcIP: src.AddrPort().Addr().Unmap(),
			SrcPort: uint16(src.Port), Host: host, DstPort: port,
		}
		in.HandleUDPPacket(packet, metadata)
		got := sink.packet
		key := got.Key()
		if _, ok := routes[key]; !ok {
			proxy, err := tunnel.ResolveRoute(got.Metadata().Clone())
			if err != nil {
				t.Fatal(err)
			}
			routes[key] = proxy.Name()
		}
		if routes[key] != want || got.Metadata() != metadata || metadata.SourceAddress() != src.String() {
			t.Fatalf("route %s, metadata %+v", routes[key], got.Metadata())
		}
		n, err := got.WriteBack(got.Data(), reply)
		got.Drop()
		if err != nil || n != 6 || string(packet.reply) != "packet" || packet.replyAddr != reply || !packet.dropped {
			t.Fatal("UDP writeback or packet ownership changed")
		}
		return key
	}
	if key := send(constant.TUN, "ordinary.invalid", 443, "DIRECT"); key != src.String() {
		t.Fatal("non-chain NAT changed")
	}
	in.strict.Store(true)
	first := send(constant.TUN, "ordinary.invalid", 443, "DIRECT")
	if first == src.String() || send(constant.TUN, "ordinary.invalid", 443, "DIRECT") != first {
		t.Fatal("strict traffic must have stable keys separate from previous sessions")
	}
	send(constant.TUN, "example.com", 443, aiGroupName)
	if send(constant.TUN, "ordinary.invalid", 8443, "DIRECT") == first {
		t.Fatal("different ports shared a NAT key")
	}
	if send(constant.SOCKS5, "ordinary.invalid", 443, "DIRECT") == first {
		t.Fatal("different inbounds shared a NAT key")
	}
	send(constant.SOCKS5, "www.example.com", 443, aiGroupName)
}

func TestAIChainDropsExplicitRoutingOverrides(t *testing.T) {
	raw := config.DefaultRawConfig()
	raw.MixedPort = 7890
	raw.ProxyGroup = []map[string]any{{"name": aiGroupName, "type": "select", "proxies": []string{"REJECT"}}}
	raw.Rule = []string{"DOMAIN-SUFFIX,example.com," + aiGroupName, "MATCH,DIRECT"}
	raw.SubRules = map[string][]string{"other": {"MATCH,DIRECT"}}
	raw.Listeners = []map[string]any{
		{"type": "mixed", "name": "explicit", "port": "18080", "proxy": "DIRECT"},
		{"type": "http", "name": "alternate", "port": "18081", "rule": "other"},
	}
	raw.Tunnels = []LC.Tunnel{{Network: []string{"tcp"}, Address: "127.0.0.1:18082", Target: "example.com:443", Proxy: "DIRECT"}}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		t.Fatal(err)
	}
	if len(cfg.Listeners) != 2 || len(cfg.Tunnels) != 1 {
		t.Fatal("fixture must include custom inbounds and a static tunnel")
	}
	if err := installAIChain(cfg, &AIChainParams{}); err != nil {
		t.Fatal(err)
	}
	if len(cfg.Listeners) != 0 || len(cfg.Tunnels) != 0 || cfg.General.MixedPort != 7890 {
		t.Fatal("strict mode must retain the normal mixed port without custom routing overrides")
	}
	wasRunning := isRunning.Swap(false)
	defer isRunning.Store(wasRunning)
	withCurrentConfig(t, cfg)
	cfg.General.Tun.Enable = true // already authorized by the host
	autoRoute := false
	if err := updateConfig(&UpdateParams{Tun: &tunSchema{Enable: false, AutoRoute: &autoRoute}}); err != nil {
		t.Fatal(err)
	}
	if !cfg.General.Tun.Enable || !cfg.General.Tun.AutoRoute {
		t.Fatal("hot update bypassed TUN routing")
	}
}

type chainTestListener struct {
	constant.InboundListener
	closed bool
}

func (*chainTestListener) Listen(constant.Tunnel) error { return nil }
func (l *chainTestListener) Close() error {
	l.closed = true
	return nil
}

func TestAIChainInvalidDefinitionStaysClosed(t *testing.T) {
	var setup SetupParams
	if err := json.Unmarshal([]byte(`{"ai-chain":{"fronts":[{"name":"a","type":"socks5","server":"a.example","port":443}],"exit":{"name":"b","type":"ss","server":"b.example","port":443}}}`), &setup); err != nil || setup.AIChain == nil || !setup.AIChain.valid() {
		t.Fatalf("invalid setup decode: %v", err)
	}
	for key, value := range map[string]any{"type": "direct", "dialer-proxy": "DIRECT", "Dialer_Proxy": "DIRECT", "network": "quic", "certificate": "file", "server": "::1", "port": 70000, "plugin": "obfs"} {
		invalid := maps.Clone(setup.AIChain.Exit)
		invalid[key] = value
		if chainNodeOK(invalid) {
			t.Errorf("unsafe node %s", key)
		}
	}
	setup.AIChain.Exit = maps.Clone(setup.AIChain.Fronts[0])
	if setup.AIChain.valid() {
		t.Fatal("loop accepted")
	}
}

func TestAIChainBadConfigCannotFallbackToDirect(t *testing.T) {
	defer desktopIngress.strict.Store(desktopIngress.strict.Load())
	home := t.TempDir()
	previous := constant.Path.HomeDir()
	constant.SetHomeDir(home)
	t.Cleanup(func() { constant.SetHomeDir(previous) })
	keepTunnel(t)
	withCurrentConfig(t, nil)
	if err := os.WriteFile(filepath.Join(home, "config.yaml"), []byte("proxies: [unterminated\n"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := applyConfig(&SetupParams{AIChain: &AIChainParams{}}); err == nil {
		t.Fatal("accepted broken config")
	}
	mode, ipv6, address, find := tunnel.Direct, true, "127.0.0.1:0", process.FindProcessOff
	if err := updateConfig(&UpdateParams{Mode: &mode, IPv6: &ipv6, ExternalController: &address, FindProcessMode: &find}); err != nil {
		t.Fatal(err)
	}
	if currentConfig.Controller.ExternalController != "" || currentConfig.General.FindProcessMode == process.FindProcessOff {
		t.Fatal("hot update bypassed the chain")
	}
	metadata := &constant.Metadata{NetWork: constant.TCP, Host: "www.example.com", DstPort: 443}
	p, err := tunnel.ResolveRoute(metadata)
	if err != nil || p == nil || p.Name() != aiGroupName || currentConfig.General.IPv6 || chainFor(currentConfig).Now() != "REJECT" {
		t.Fatalf("broken config permitted traffic: %v, %v", p, err)
	}
}

func TestAIChainSetupBindsDNSAndCancelsStaleProbes(t *testing.T) {
	defer desktopIngress.strict.Store(desktopIngress.strict.Load())
	home := t.TempDir()
	previous := constant.Path.HomeDir()
	constant.SetHomeDir(home)
	t.Cleanup(func() { constant.SetHomeDir(previous) })
	keepTunnel(t)
	withCurrentConfig(t, nil)
	raw := `mode: rule
ipv6: false
proxy-groups:
 - name: "🛡️ AI 出口"
   type: select
   proxies: [REJECT]
   empty-fallback: REJECT
rules:
 - "DOMAIN-SUFFIX,example.com,🛡️ AI 出口"
 - DOMAIN-SUFFIX,example.com,REJECT
 - MATCH,DIRECT
dns:
  enable: true
  prefer-h3: true
  enhanced-mode: fake-ip
  nameserver: [127.0.0.1]
  nameserver-policy:
    "+.example.com": ["https://127.0.0.1/dns-query#` + url.PathEscape(aiGroupName) + `"]
    "service.example.com": [127.0.0.2]
`
	if err := os.WriteFile(runningConfigPath(), []byte(raw), 0600); err != nil {
		t.Fatal(err)
	}
	makeNode := func(port int) map[string]any {
		return map[string]any{"name": "local", "type": "http", "server": "127.0.0.1", "port": port}
	}
	params := &SetupParams{AIChain: &AIChainParams{ID: "fixture", Fronts: []map[string]any{makeNode(25251)}, Exit: makeNode(25252)}}
	wasRunning := isRunning.Swap(false)
	defer isRunning.Store(wasRunning)
	stale := &chainTestListener{}
	listener.PatchInboundListeners(map[string]constant.InboundListener{"old": stale}, tunnel.Tunnel, true)
	defer listener.PatchInboundListeners(nil, tunnel.Tunnel, true)
	if err := applyConfig(params); err != nil {
		t.Fatal(err)
	}
	if !stale.closed || tunnel.Status() != tunnel.Running || !desktopIngress.strict.Load() {
		t.Fatal("old listener survived strict setup or tunnel remained in loading mode")
	}
	chain := chainFor(currentConfig)
	if chain == nil || chain.cancel != nil || chain.Now() != "REJECT" {
		t.Fatal("inactive chain should stay closed and make no probes")
	}
	policy := currentConfig.DNS.NameServerPolicy[0]
	if policy.Matcher == nil || !policy.Matcher.MatchDomain("SERVICE.example.com.") || !policy.Matcher.MatchDomain("example.com") || policy.Matcher.MatchDomain("unrelatedexample.com") {
		t.Fatal("domain policy would allow a more specific subscription rule to win")
	}
	ns := policy.NameServers[0]
	if ns.ProxyAdapter != currentConfig.Proxies[aiGroupName] || ns.PreferH3 {
		t.Fatal("DoH transport not bound to gated TCP")
	}
	begin := make(chan struct{})
	end := make(chan struct{})
	chain.probe = func(ctx context.Context, p constant.Proxy) bool {
		close(begin)
		<-ctx.Done()
		close(end)
		return true
	}
	isRunning.Store(true)
	syncAIChain(currentConfig)
	snapshot := handleNetworkSnapshot()
	if snapshot.AIChainID != "fixture" || snapshot.AIChainNow != "UNAVAILABLE" || chain.cancel != nil {
		t.Fatalf("missing TUN reported as ready: %+v", snapshot)
	}
	chain.sync(true, nil) // simulate an authorized, active TUN without system changes
	defer chain.stop()
	select {
	case <-begin:
	case <-time.After(time.Second):
		t.Fatal("no probe after start")
	}
	isRunning.Store(false)
	if err := applyConfig(&SetupParams{AIChain: &AIChainParams{}}); err != nil {
		t.Fatal(err)
	}
	select {
	case <-end:
	case <-time.After(time.Second):
		t.Fatal("old probe not canceled")
	}
	if chain.Now() != "REJECT" || chainFor(currentConfig).Now() != "REJECT" {
		t.Fatal("stale probe reopened a chain")
	}
	isRunning.Store(true)
	if got := handleNetworkSnapshot().AIChainNow; got != "UNAVAILABLE" {
		t.Fatalf("missing nodes should require rebinding, got %q", got)
	}
	if _, err := ns.ProxyAdapter.DialContext(t.Context(), &constant.Metadata{NetWork: constant.TCP}); !errors.Is(err, errChainBlocked) {
		t.Fatal("superseded DNS client can still dial")
	}
}
