package core

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"net"
	"net/http"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	"github.com/metacubex/mihomo/adapter"
	"github.com/metacubex/mihomo/adapter/outbound"
	"github.com/metacubex/mihomo/common/buf"
	N "github.com/metacubex/mihomo/common/net"
	"github.com/metacubex/mihomo/component/process"
	"github.com/metacubex/mihomo/component/proxydialer"
	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/constant/provider"
	"github.com/metacubex/mihomo/listener"
	"github.com/metacubex/mihomo/rules/wrapper"
	"github.com/metacubex/mihomo/tunnel"
)

const (
	aiGroupName     = "🛡️ AI 出口"
	aiChainInterval = 15 * time.Second
	aiChainTimeout  = 6 * time.Second
)

var errChainBlocked = errors.New("AI chain blocked")

// ReCreateTun can retain an existing listener across configuration changes.
// Keep one wrapper for its lifetime. sing-tun also requires provider.Tunnel.
type listenerAPI interface {
	constant.Tunnel
	provider.Tunnel
}

type chainIngress struct {
	listenerAPI
	strict atomic.Bool
}

var desktopIngress = &chainIngress{listenerAPI: tunnel.Tunnel}

type chainPacket struct {
	constant.UDPPacket
	local net.Addr
}

func (p *chainPacket) LocalAddr() net.Addr { return p.local }

// A config already applying when the host died can briefly resume mihomo.
func (t *chainIngress) HandleTCPConn(conn net.Conn, metadata *constant.Metadata) {
	if hostLost() {
		_ = conn.Close()
		return
	}
	t.listenerAPI.HandleTCPConn(conn, metadata)
}

func (t *chainIngress) HandleUDPPacket(packet constant.UDPPacket, metadata *constant.Metadata) {
	if hostLost() {
		packet.Drop()
		return
	}
	if t.strict.Load() {
		// Mihomo chooses a route once per NAT key, normally the source
		// address alone. Different targets on the same socket must be
		// matched separately. Metadata and WriteBack retain the real tuple.
		source := packet.LocalAddr()
		key := metadata.Type.String() + "\x00" + source.String() + "\x00" + metadata.RemoteAddress()
		packet = &chainPacket{packet, N.NewCustomAddr(source.Network(), key, source)}
	}
	t.listenerAPI.HandleUDPPacket(packet, metadata)
}

type AIChainParams struct {
	ID     string           `json:"id,omitempty"`
	Fronts []map[string]any `json:"fronts"`
	Exit   map[string]any   `json:"exit"`
}

// The hop definitions stay private to this adapter. An include-all group, a
// saved selector pick or a provider publishing the same name cannot choose one.
type aiChain struct {
	*outbound.Base
	params *AIChainParams
	probe  chainProbe

	linkCheck atomic.Pointer[time.Time]
	worker    sync.WaitGroup
	drain     sync.Mutex
	mu        sync.Mutex
	cancel    context.CancelFunc
	active    *chainPath
}

type chainPath struct {
	ctx     context.Context
	cancel  context.CancelFunc
	index   int
	front   constant.Proxy
	exit    constant.Proxy
	dials   sync.WaitGroup
	streams map[*chainConn]struct{}
}

type chainConn struct {
	constant.Conn
	chain  *aiChain
	path   *chainPath
	closed sync.Once
}

func (c *chainConn) Upstream() any { return c.Conn }

func (c *chainConn) Write(data []byte) (int, error) {
	if c.path.ctx.Err() != nil || !c.chain.linkFresh() {
		return 0, errChainBlocked
	}
	return c.Conn.Write(data)
}

func (c *chainConn) WriteBuffer(buffer *buf.Buffer) error {
	if c.path.ctx.Err() != nil || !c.chain.linkFresh() {
		buffer.Release()
		return errChainBlocked
	}
	return c.Conn.WriteBuffer(buffer)
}

func (c *chainConn) Close() error {
	var err error
	c.closed.Do(func() {
		err = c.Conn.Close()
		c.chain.mu.Lock()
		delete(c.path.streams, c)
		c.chain.mu.Unlock()
	})
	return err
}

func chainFor(cfg *config.Config) *aiChain {
	if cfg == nil {
		return nil
	}
	chain, _ := adapterAs[*aiChain](cfg.Proxies[aiGroupName])
	return chain
}

func installAIChain(cfg *config.Config, params *AIChainParams) error {
	group, ok := cfg.Proxies[aiGroupName].(*adapter.Proxy)
	if !ok || group.Type() != constant.Selector || len(cfg.Rules) == 0 || cfg.Rules[0].Adapter() != aiGroupName {
		return errChainBlocked
	}
	cfg.General.Mode = tunnel.Rule
	cfg.General.IPv6 = false
	cfg.General.Tun.AutoRoute = true
	cfg.DNS.IPv6 = false
	if cfg.General.FindProcessMode == process.FindProcessOff {
		cfg.General.FindProcessMode = process.FindProcessStrict
	}
	// The REST API can switch modes or replace the entire config without
	// passing through applyConfig. Keep only the application's own bridge.
	cfg.Controller = &config.Controller{}
	// An inbound's proxy or rule option and a static tunnel's target proxy
	// take precedence over top-level rules, even in Rule mode.
	cfg.Listeners = nil
	cfg.Tunnels = nil
	// Replace the adapter before publication, preserving references held by
	// mihomo's compatible providers. match() skips a non-UDP adapter, so claim
	// UDP here and let Base.ListenPacketContext reject it without a rematch.
	group.ProxyAdapter = &aiChain{
		Base:   outbound.NewBase(outbound.BaseOption{Name: aiGroupName, Type: constant.Selector, UDP: true}),
		params: params,
		probe:  probeAIPath,
	}
	for i, rule := range cfg.Rules {
		if rule.Adapter() != aiGroupName || (rule.RuleType() != constant.DomainSuffix && rule.RuleType() != constant.Domain) {
			continue
		}
		// Keep mihomo's normal hit counters on the outer wrapper.
		if outer, ok := rule.(constant.RuleWrapper); ok {
			rule = outer.Unwrap()
		}
		cfg.Rules[i] = wrapper.NewRuleWrapper(chainDomainRule{
			Rule: rule, target: chainDomain{name: rule.Payload(), suffix: rule.RuleType() == constant.DomainSuffix},
		})
	}
	for i := range cfg.DNS.NameServerPolicy {
		policy := &cfg.DNS.NameServerPolicy[i]
		if len(policy.NameServers) == 0 || policy.NameServers[0].ProxyName != aiGroupName {
			continue
		}
		name, suffix := strings.CutPrefix(policy.Domain, "+.")
		if name == "" || strings.HasPrefix(name, ".") || strings.Contains(name, "*") {
			continue
		}
		// A separate matcher precedes the subscription's trie, which would
		// otherwise let a more specific domain override the protected suffix.
		policy.Matcher = chainDomain{name: strings.ToLower(name), suffix: suffix}
		for j := range policy.NameServers {
			ns := &policy.NameServers[j]
			ns.PreferH3 = false
			ns.ProxyAdapter = group
		}
	}
	return nil
}

type chainDomain struct {
	name   string
	suffix bool
}

func (s chainDomain) MatchDomain(domain string) bool {
	if domain == "" {
		return false
	}
	name := strings.TrimSuffix(strings.ToLower(domain), ".")
	return name == s.name || s.suffix && strings.HasSuffix(name, "."+s.name)
}

type chainDomainRule struct {
	constant.Rule
	target chainDomain
}

func (r chainDomainRule) Match(m *constant.Metadata, _ constant.RuleMatchHelper) (bool, string) {
	// RuleHost alone lets sniffed names mask a protected CONNECT target.
	return r.target.MatchDomain(m.Host) || r.target.MatchDomain(m.SniffHost), r.Adapter()
}

func (c *aiChain) Now() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.usableLocked() {
		return "REJECT"
	}
	return "AI#" + strconv.Itoa(c.active.index+1)
}

func (c *aiChain) routeKey() string {
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.usableLocked() {
		return "REJECT"
	}
	return chainRouteKey(c.active.exit.Name(), c.active.front.Name())
}

func chainRouteKey(exit, front string) string {
	return fmt.Sprintf("%q %q %q", aiGroupName, exit, front)
}

func (c *aiChain) MarshalJSON() ([]byte, error) {
	return json.Marshal(map[string]any{
		"type": c.Type().String(), "all": []string{"REJECT"}, "now": c.Now(),
		"emptyFallback": "REJECT",
	})
}

func (c *aiChain) DialContext(ctx context.Context, metadata *constant.Metadata) (constant.Conn, error) {
	if metadata.NetWork != constant.TCP || metadata.DstIP.Is6() || isIPv6Host(metadata.Host) {
		return nil, errChainBlocked
	}
	c.mu.Lock()
	p := c.active
	if !c.usableLocked() || ctx.Err() != nil {
		c.mu.Unlock()
		return nil, errChainBlocked
	}
	p.dials.Add(1)
	c.mu.Unlock()
	defer p.dials.Done()
	dialCtx, cancel := context.WithCancel(ctx)
	stop := context.AfterFunc(p.ctx, cancel)
	conn, err := p.exit.DialContext(dialCtx, metadata)
	stop()
	cancel()
	if err != nil {
		if ctx.Err() == nil {
			c.retire(p)
		}
		return nil, errChainBlocked
	}
	conn.AppendToChains(p.front)
	conn.AppendToChains(c)
	tracked := &chainConn{Conn: conn, chain: c, path: p}
	c.mu.Lock()
	if p != c.active || !c.usableLocked() || ctx.Err() != nil {
		c.mu.Unlock()
		_ = conn.Close()
		return nil, errChainBlocked
	}
	p.streams[tracked] = struct{}{}
	c.mu.Unlock()
	return tracked, nil
}

func isIPv6Host(host string) bool {
	ip, err := netip.ParseAddr(strings.Trim(host, "[]"))
	return err == nil && ip.Is6()
}

func (c *aiChain) retire(p *chainPath) {
	c.drain.Lock()
	defer c.drain.Unlock()
	c.mu.Lock()
	if p == nil || p != c.active {
		c.mu.Unlock()
		return
	}
	c.active = nil
	streams := p.streams
	p.streams = nil
	c.mu.Unlock()
	p.cancel()
	for conn := range streams {
		_ = conn.Close()
	}
}

func (c *aiChain) drainPath(p *chainPath) {
	c.retire(p)
	if p != nil {
		// A dial failure can itself retire the path. Wait outside drain.
		p.dials.Wait()
	}
}

func (c *aiChain) stop() {
	if c == nil || c.cancel == nil {
		return
	}
	c.cancel()
	c.cancel = nil
	c.mu.Lock()
	p := c.active
	c.mu.Unlock()
	c.drainPath(p)
	c.worker.Wait()
}

func syncAIChain(cfg *config.Config) {
	if chain := chainFor(cfg); chain != nil {
		active := listener.GetTunConf()
		chain.sync(cfg.General.Tun.Enable && active.Enable && active.AutoRoute, chainLinkCheck(active))
	}
}

func (c *aiChain) sync(tunReady bool, check func() bool) {
	if !tunReady || !isRunning.Load() || hostLost() || !c.params.valid() {
		c.stop()
		return
	}
	if c.cancel != nil {
		return
	}
	ctx, cancel := context.WithCancel(hostContext())
	c.cancel = cancel
	if check != nil {
		c.linkCheck.Store(&time.Time{})
		c.worker.Go(func() { c.watchLink(ctx, check) })
		return
	}
	c.linkCheck.Store(nil)
	c.worker.Go(func() { c.monitor(ctx) })
}

func (c *aiChain) monitor(ctx context.Context) {
	for ctx.Err() == nil {
		for i := range c.params.Fronts {
			if ctx.Err() != nil {
				return
			}
			c.tryPath(ctx, i)
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(aiChainInterval):
		}
	}
}

func (p *AIChainParams) frontForDial(index int) map[string]any {
	front := p.Fronts[index]
	names := make(map[string]bool, len(p.Fronts))
	for _, candidate := range p.Fronts {
		name, _ := candidate["name"].(string)
		if names[name] {
			// Route hits carry names, not the originating subscription IDs.
			front = maps.Clone(front)
			front["name"] = fmt.Sprintf("AI#%d · %s", index+1, front["name"])
			break
		}
		names[name] = true
	}
	return front
}

type chainProbe func(context.Context, constant.Proxy) bool

func (params *AIChainParams) openPath(ctx context.Context, index int) (path *chainPath) {
	front, err := adapter.ParseProxy(params.frontForDial(index))
	if err != nil {
		return nil
	}
	defer func() {
		if path == nil {
			_ = front.Close()
		}
	}()
	exit, err := adapter.ParseProxy(params.Exit, adapter.WithDialerForAPI(proxydialer.New(front, false)))
	if err != nil {
		return nil
	}
	pathCtx, cancel := context.WithCancel(ctx)
	return &chainPath{
		ctx: pathCtx, cancel: cancel, index: index,
		front: front, exit: exit, streams: make(map[*chainConn]struct{}),
	}
}

func (p *chainPath) close() {
	p.cancel()
	_ = p.exit.Close()
	_ = p.front.Close()
}

func (c *aiChain) tryPath(ctx context.Context, index int) {
	p := c.params.openPath(ctx, index)
	if p == nil {
		return
	}
	defer p.close()
	defer c.drainPath(p)
	for p.ctx.Err() == nil {
		probeCtx, finish := context.WithTimeout(p.ctx, aiChainTimeout)
		ok := c.probe(probeCtx, p.exit) && probeCtx.Err() == nil
		finish()
		if !ok {
			return
		}
		c.mu.Lock()
		if p.ctx.Err() != nil || p.streams == nil {
			c.mu.Unlock()
			return
		}
		c.active = p
		c.mu.Unlock()
		select {
		case <-p.ctx.Done():
			return
		case <-time.After(aiChainInterval):
		}
	}
}

func probeAIPath(ctx context.Context, exit constant.Proxy) bool {
	return probeChain204(ctx, exit, "www.gstatic.com:443", &tls.Config{ServerName: "www.gstatic.com"})
}

// Dial synchronously. An http.Transport can continue dialing after the
// request has been canceled, racing adapter shutdown on stop or reload.
func probeChain204(ctx context.Context, exit constant.Proxy, address string, cfg *tls.Config) bool {
	metadata, err := probeMetadata(address)
	if err != nil {
		return false
	}
	conn, err := exit.DialContext(ctx, metadata)
	if err != nil {
		return false
	}
	defer conn.Close()
	defer N.SetupContextForConn(ctx, conn)(nil)
	client := tls.Client(conn, cfg)
	req, err := http.NewRequestWithContext(ctx, http.MethodHead, "https://"+address+"/generate_204", nil)
	if err != nil || req.Write(client) != nil {
		return false
	}
	resp, err := http.ReadResponse(bufio.NewReader(io.LimitReader(client, 64<<10)), req)
	if err != nil {
		return false
	}
	_ = resp.Body.Close()
	return resp.StatusCode == http.StatusNoContent
}

func (p *AIChainParams) valid() bool {
	if len(p.Fronts) < 1 || len(p.Fronts) > 8 {
		return false
	}
	seen := make(map[string]bool)
	for _, node := range append([]map[string]any{p.Exit}, p.Fronts...) {
		if !chainNodeOK(node) {
			return false
		}
		host := strings.TrimSuffix(strings.ToLower(node["server"].(string)), ".")
		port, _ := strconv.ParseUint(fmt.Sprint(node["port"]), 10, 16)
		key := host + ":" + strconv.FormatUint(port, 10)
		if seen[key] {
			return false
		}
		seen[key] = true
	}
	return true
}

func chainNodeOK(node map[string]any) bool {
	switch node["type"] {
	case "anytls", "ss", "ssr", "socks5", "http", "vmess", "vless", "trojan", "snell":
	default:
		return false
	}
	for key, value := range node {
		switch strings.ReplaceAll(strings.ToLower(key), "_", "-") {
		case "dialer-proxy", "plugin", "plugin-opts", "certificate", "private-key", "interface-name", "routing-mark", "xhttp-opts":
			return false
		case "network":
			switch value {
			case "", "tcp", "ws", "grpc", "h2", "http", "httpupgrade":
			default:
				return false
			}
		}
	}
	name, _ := node["name"].(string)
	server, _ := node["server"].(string)
	port, err := strconv.ParseUint(fmt.Sprint(node["port"]), 10, 16)
	return err == nil && port > 0 && strings.TrimSpace(name) != "" && server != "" && !strings.ContainsAny(server, ":/@[]") && strings.IndexFunc(server, unicode.IsSpace) < 0
}

func rejectedConfig(strict bool, previous *config.Config) (*config.Config, error) {
	raw := config.DefaultRawConfig()
	if !strict {
		return config.ParseRawConfig(raw)
	}
	raw.Rule = []string{"MATCH," + aiGroupName}
	raw.ProxyGroup = []map[string]any{{"name": aiGroupName, "type": "select", "proxies": []string{"REJECT"}, "empty-fallback": "REJECT"}}
	cfg, err := config.ParseRawConfig(raw)
	if err != nil {
		return nil, err
	}
	if previous != nil {
		cfg.General.Inbound = previous.General.Inbound
		cfg.Users = previous.Users
	}
	return cfg, installAIChain(cfg, &AIChainParams{})
}
