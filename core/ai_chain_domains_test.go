package core

import (
	"net/url"
	"testing"

	"github.com/metacubex/mihomo/config"
	"github.com/metacubex/mihomo/constant"
	"github.com/metacubex/mihomo/tunnel"
)

func TestAIGuardSharedTenantAndDesktopProcess(t *testing.T) {
	keepTunnel(t)
	raw := `mode: rule
proxy-groups:
  - name: "🛡️ AI 出口"
    type: select
    proxies: [REJECT]
rule-providers:
  flclash-ai:
    type: inline
    behavior: domain
    payload: ["+.mcp.test", "client.shared.test"]
rules:
  - 'PROCESS-PATH-REGEX,/ChatGPT\.app/Contents/,🛡️ AI 出口'
  - MATCH,DIRECT
dns:
  enable: true
  nameserver: [127.0.0.1]
  nameserver-policy:
    "rule-set:flclash-ai": ["https://127.0.0.1/dns-query#` + url.PathEscape(aiGroupName) + `"]
    "client.shared.test,api.mcp.test": [127.0.0.2]
`
	cfg, err := config.Parse([]byte(raw))
	if err != nil {
		t.Fatal(err)
	}
	tunnel.UpdateRules(cfg.Rules, cfg.SubRules, cfg.RuleProviders)
	if err := cfg.RuleProviders["flclash-ai"].Initial(); err != nil {
		t.Fatal(err)
	}
	policy := cfg.DNS.NameServerPolicy[0]
	if policy.Matcher == nil || policy.NameServers[0].ProxyName != aiGroupName {
		t.Fatal("missing separate AI resolver policy")
	}
	for host, want := range map[string]bool{
		"client.shared.test": true, "api.mcp.test": true, "mcp.test": true,
		"sub.client.shared.test": false, "other.shared.test": false,
	} {
		if policy.Matcher.MatchDomain(host) != want {
			t.Errorf("unexpected single-hop resolver match for %q", host)
		}
	}
	for path, want := range map[string]bool{
		"/Applications/ChatGPT.app/Contents/MacOS/ChatGPT":                               true,
		"/Applications/ChatGPT.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper": true,
		"/Applications/Google Chrome.app/Contents/MacOS/Google Chrome":                   false,
		"/Applications/MyChatGPT.app/Contents/MacOS/ChatGPT":                             false,
		"": false,
	} {
		m := &constant.Metadata{Host: "a.nel.cloudflare.com", ProcessPath: path}
		if got, _ := cfg.Rules[0].Match(m, constant.RuleMatchHelper{}); got != want {
			t.Errorf("unexpected process match for %q", path)
		}
	}
}

func TestAIChainExactDomainsMatchBothNamesAndUseGatedDNS(t *testing.T) {
	raw := `mode: rule
proxy-groups:
  - name: "🛡️ AI 出口"
    type: select
    proxies: [REJECT]
    empty-fallback: REJECT
rules:
  - "DOMAIN,client.shared.test,🛡️ AI 出口"
  - "DOMAIN-SUFFIX,mcp.test,🛡️ AI 出口"
  - MATCH,DIRECT
dns:
  enable: true
  prefer-h3: true
  nameserver: [127.0.0.1]
  nameserver-policy:
    "+.mcp.test,client.shared.test": ["https://127.0.0.1/dns-query#` + url.PathEscape(aiGroupName) + `"]
    "client.shared.test": [127.0.0.2]
`
	cfg, err := config.Parse([]byte(raw))
	if err != nil {
		t.Fatal(err)
	}
	if err := installAIChain(cfg, &AIChainParams{}); err != nil {
		t.Fatal(err)
	}
	policies := cfg.DNS.NameServerPolicy
	if len(policies) != 3 || policies[1].Matcher == nil || policies[2].Matcher != nil {
		t.Fatal("only the guard policies should be promoted to independent matchers")
	}
	ns := policies[1].NameServers[0]
	if ns.ProxyAdapter != cfg.Proxies[aiGroupName] || ns.PreferH3 {
		t.Fatal("exact DoH target not gated by the chain")
	}
	for host, want := range map[string]bool{
		"client.shared.test":     true,
		"CLIENT.shared.test.":    true,
		"sub.client.shared.test": false,
		"other.shared.test":      false,
		"client.shared.test.io":  false,
	} {
		if policies[1].Matcher.MatchDomain(host) != want {
			t.Errorf("unexpected DNS match for %q", host)
		}
		for _, m := range []*constant.Metadata{
			{Host: host, SniffHost: "unrelated.test"},
			{Host: "unrelated.test", SniffHost: host},
		} {
			if got, _ := cfg.Rules[0].Match(m, constant.RuleMatchHelper{}); got != want {
				t.Errorf("unexpected route match for %q / %q", m.Host, m.SniffHost)
			}
		}
	}
}
