import 'package:fl_clash/common/dns_domain_provider.dart';
import 'package:fl_clash/models/clash_config.dart';

/// While the AI guard is on, AI traffic leaves only through this group, which
/// holds the profile's real proxies and nothing that connects directly.
const aiGuardGroupName = '🛡️ AI 出口';

const aiGuardDomains = [
  'anthropic.com',
  'claude.ai',
  'claude.com',
  'claudeusercontent.com',
  'claudemcpclient.com',
  'claudemcpcontent.com',
  'clau.de',
  'openai.com',
  'chatgpt.com',
  'oaistatic.com',
  'oaiusercontent.com',
  'gemini.google.com',
  'generativelanguage.googleapis.com',
  'aistudio.google.com',
];

const aiGuardExactHosts = {
  'anthropic.auth0.com',
  'anthropic-com.ghost.io',
  'anthropic.com.cdn.cloudflare.net',
  'servd-anthropic-website.b-cdn.net',
  'claude-code.mintlify.site',
};

final _guardDomainRules = [
  for (final domain in aiGuardDomains) 'DOMAIN-SUFFIX,$domain',
  for (final host in aiGuardExactHosts) 'DOMAIN,$host',
];

final _guardDnsPatterns = [
  for (final domain in aiGuardDomains) '+.$domain',
  ...aiGuardExactHosts,
];

bool matchesAiGuardHost(String host) =>
    aiGuardExactHosts.contains(host) ||
    aiGuardDomains.any((domain) => host == domain || host.endsWith('.$domain'));

const _npmClaude = r'/node_modules/@anthropic-ai/claude-code/bin/claude\.exe$';
final _cliBinary = RegExp(
  '$_npmClaude|'
  r'/\.local/share/claude/versions/[^/]+$',
);

String aiProcessName(String name, String path) =>
    path.startsWith('/') && _cliBinary.hasMatch(path) ? 'claude' : name;

const aiGuardProcessRules = [
  r'PROCESS-PATH-REGEX,/ChatGPT\.app/Contents/',
  r'PROCESS-PATH-REGEX,/Claude\.app/Contents/',
  r'PROCESS-PATH-REGEX,/Application Support/Claude/',
  r'PROCESS-PATH-REGEX,/\.local/share/claude/',
  'PROCESS-PATH-REGEX,$_npmClaude',
  'PROCESS-NAME,claude',
];

const _guardDnsServers = [
  'https://1.1.1.1/dns-query',
  'https://8.8.8.8/dns-query',
];

const _chainProcessRules = [
  r'PROCESS-PATH-REGEX,/Codex\.app/Contents/',
  'PROCESS-NAME,codex',
];

Map<String, dynamic> aiGuardGroup({bool strict = false}) => {
  'name': aiGuardGroupName,
  'type': 'select',
  'proxies': ['REJECT'],
  if (!strict) ...{
    'include-all': true,
    'exclude-type': 'Direct|Compatible|Pass|Dns',
  },
  'empty-fallback': 'REJECT',
};

List<String> aiGuardRules({bool strict = false}) => [
  for (final target in [aiGuardGroupName, if (strict) 'REJECT']) ...[
    for (final rule in _guardDomainRules) '$rule,$target',
    for (final rule in aiGuardProcessRules) '$rule,$target',
    if (strict)
      for (final rule in _chainProcessRules) '$rule,$target',
  ],
];

/// An enterprise DNS suffix includes all descendants. A literal filter does not.
bool coversAiDomain(String pattern, {bool asSuffix = true}) {
  final value = pattern.trim().toLowerCase().replaceFirst(_trailingDots, '');
  if (value.isEmpty || value.contains(':')) return false;
  final plus = value.startsWith('+.');
  final name = plus ? value.substring(2) : value;
  final prefix = plus ? r'(?:^|\.)' : (name.startsWith('.') ? '' : '^');
  final glob = name.contains('*')
      ? RegExp('$prefix${RegExp.escape(name).replaceAll(r'\*', '[^.]*')}\$')
      : null;
  final bare = name.replaceFirst(RegExp(r'^\*?\.'), '');
  if (aiGuardExactHosts.contains(name) ||
      (glob != null && aiGuardExactHosts.any(glob.hasMatch)) ||
      ((asSuffix || plus || name.startsWith('.')) &&
          aiGuardExactHosts.any((host) => host.endsWith('.$bare')))) {
    return true;
  }
  for (final domain in aiGuardDomains) {
    if (bare == domain ||
        domain.endsWith('.$bare') ||
        bare.endsWith('.$domain') ||
        (glob != null &&
            (glob.hasMatch(domain) || glob.hasMatch('www.$domain')))) {
      return true;
    }
  }
  return false;
}

List<String> _strings(Object? value) =>
    value is List ? [for (final item in value) item.toString()] : <String>[];

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

final _trailingDots = RegExp(r'\.+$');

bool _protectedHostPattern(String pattern) {
  final name = pattern.trim().toLowerCase().replaceFirst(_trailingDots, '');
  if (coversAiDomain(name, asSuffix: false)) return true;
  if (!name.contains('*')) return false;
  // A wildcard can appear in any label, e.g. api.*.com covers api.openai.com.
  final labels = name.split('.').reversed.toList();
  return aiGuardDomains.any((domain) {
    var index = 0;
    for (final label in domain.split('.').reversed) {
      if (index == labels.length) return false;
      final part = labels[index++];
      if (part.isEmpty || part == '+') return true;
      if (part != '*' && part != label) return false;
    }
    return true;
  });
}

bool _protectedHostAlias(Object? value) {
  if (value is List) return value.any(_protectedHostAlias);
  if (value is! String) return false;
  final name = value.trim().toLowerCase().replaceFirst(_trailingDots, '');
  return matchesAiGuardHost(name);
}

void _lockChainConfig(Map rawConfig, {required bool bypassPrivateRoute}) {
  final tun = _mapOf(rawConfig['tun']);
  // Whitelist transport settings so new route filters cannot narrow capture.
  rawConfig['tun'] = {
    for (final key in const [
      'enable',
      'device',
      'stack',
      'mtu',
      'congestion-controller',
      'gso',
      'gso-max-size',
      'udp-timeout',
      'icmp-timeout',
      'disable-icmp-forwarding',
      'endpoint-independent-nat',
      'recvmsgx',
      'sendmsgx',
    ])
      if (tun.containsKey(key)) key: tun[key],
    'auto-route': true,
    'auto-detect-interface': true,
    'strict-route': true,
    'dns-mode': 'native',
    'dns-hijack': defaultDnsHijack,
    if (bypassPrivateRoute) 'route-exclude-address': privateRouteAddress,
  };
  rawConfig['hosts'] = _mapOf(rawConfig['hosts'])
    ..removeWhere(
      (key, value) => _protectedHostPattern(key) || _protectedHostAlias(value),
    );
  rawConfig['listeners'] = [];
  rawConfig['tunnels'] = [];
  rawConfig['find-process-mode'] = 'always';
  rawConfig['external-controller'] = '';
  rawConfig['external-controller-tls'] = '';
  rawConfig['external-controller-unix'] = '';
  rawConfig['external-controller-pipe'] = '';
}

void applyAiGuardConfig(
  Map rawConfig, {
  bool strict = false,
  bool bypassPrivateRoute = false,
}) {
  if (strict) {
    _lockChainConfig(rawConfig, bypassPrivateRoute: bypassPrivateRoute);
  }
  rawConfig['mode'] = 'rule';
  rawConfig['ipv6'] = false;
  rawConfig['proxy-groups'] = [
    if (rawConfig['proxy-groups'] case final List groups)
      for (final group in groups)
        if (!(group is Map && group['name'] == aiGuardGroupName)) group,
    aiGuardGroup(strict: strict),
  ];

  final dns = _mapOf(rawConfig['dns']);
  dns['enable'] = true;
  dns['ipv6'] = false;
  if (strict) {
    dns['prefer-h3'] = false;
    dns['fake-ip-range'] = defaultDns.fakeIpRange;
  }
  dns['enhanced-mode'] = 'fake-ip';
  dns['fake-ip-range'] ??= defaultDns.fakeIpRange;
  final filter = _strings(dns['fake-ip-filter']);
  dns['fake-ip-filter'] = switch (dns['fake-ip-filter-mode']) {
    'whitelist' => [
      ...filter,
      for (final pattern in _guardDnsPatterns)
        if (!filter.contains(pattern)) pattern,
    ],
    'rule' => [
      for (final rule in _guardDomainRules) '$rule,fake-ip',
      ...filter,
    ],
    _ => [
      for (final pattern in filter)
        if (!coversAiDomain(pattern, asSuffix: false)) pattern,
    ],
  };
  var policyKey = _guardDnsPatterns.join(',');
  final policies = _mapOf(dns['nameserver-policy'])..remove(policyKey);
  // Consecutive literal policies share a trie. A separate matcher prevents a
  // subscription's more specific entry from winning. The chain does this in Go.
  if (!strict &&
      policies.keys.any(
        (key) =>
            !key.contains(':') && key.split(',').any(_protectedHostPattern),
      )) {
    final providers = _mapOf(rawConfig['rule-providers']);
    final name = addDnsDomainProvider(
      providers,
      'flclash-ai',
      List.of(_guardDnsPatterns),
    );
    rawConfig['rule-providers'] = providers;
    policyKey = 'rule-set:$name';
    policies.remove(policyKey);
  }
  final through = Uri.encodeComponent(aiGuardGroupName);
  dns['nameserver-policy'] = {
    policyKey: [for (final server in _guardDnsServers) '$server#$through'],
    ...policies,
  };
  rawConfig['dns'] = dns;

  final sniffer = _mapOf(rawConfig['sniffer']);
  final sniff = _mapOf(sniffer['sniff']);
  sniff.putIfAbsent(
    'HTTP',
    () => {
      'ports': ['80', '8080-8880'],
      'override-destination': true,
    },
  );
  sniff.putIfAbsent(
    'TLS',
    () => {
      'ports': ['443', '8443'],
    },
  );
  sniff.putIfAbsent(
    'QUIC',
    () => {
      'ports': ['443', '8443'],
    },
  );
  sniffer['enable'] = true;
  sniffer['parse-pure-ip'] = true;
  sniffer['sniff'] = sniff;
  if (sniffer['skip-domain'] case final List skipped) {
    sniffer['skip-domain'] = [
      for (final pattern in _strings(skipped))
        if (!coversAiDomain(pattern, asSuffix: false)) pattern,
    ];
  }
  rawConfig['sniffer'] = sniffer;
}
