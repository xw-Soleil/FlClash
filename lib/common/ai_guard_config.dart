/// While the AI guard is on, AI traffic leaves only through this group, which
/// holds the profile's real proxies and nothing that connects directly.
const aiGuardGroupName = '🛡️ AI 出口';

const aiGuardDomains = [
  'anthropic.com',
  'claude.ai',
  'claude.com',
  'claudeusercontent.com',
  'clau.de',
  'openai.com',
  'chatgpt.com',
  'oaistatic.com',
  'oaiusercontent.com',
];

/// Claude desktop with its helpers and the Claude Code it bundles, and
/// Claude Code from Homebrew, npm's binary or the native installer.
const aiGuardProcessRules = [
  r'PROCESS-PATH-REGEX,/Claude\.app/Contents/',
  r'PROCESS-PATH-REGEX,/Application Support/Claude/',
  r'PROCESS-PATH-REGEX,/\.local/share/claude/',
  'PROCESS-NAME,claude',
];

const _guardDnsServers = [
  'https://1.1.1.1/dns-query',
  'https://8.8.8.8/dns-query',
];

Map<String, dynamic> aiGuardGroup() => {
  'name': aiGuardGroupName,
  'type': 'select',
  'proxies': ['REJECT'],
  'include-all': true,
  'exclude-type': 'Direct|Compatible|Pass|Dns',
  'empty-fallback': 'REJECT',
};

List<String> aiGuardRules() => [
  for (final domain in aiGuardDomains)
    'DOMAIN-SUFFIX,$domain,$aiGuardGroupName',
  for (final rule in aiGuardProcessRules) '$rule,$aiGuardGroupName',
];

/// Whether a domain pattern of the kind fake-ip-filter and skip-domain take
/// covers an AI domain or one of its subdomains.
bool coversAiDomain(String pattern) {
  final value = pattern.trim().toLowerCase();
  if (value.isEmpty || value.contains(':')) return false;
  final glob = RegExp('^${RegExp.escape(value).replaceAll(r'\*', '[^.]*')}\$');
  final bare = value.replaceFirst(RegExp(r'^(\+\.|\*\.|\.)'), '');
  for (final domain in aiGuardDomains) {
    if (bare == domain ||
        domain.endsWith('.$bare') ||
        bare.endsWith('.$domain') ||
        glob.hasMatch(domain) ||
        glob.hasMatch('www.$domain')) {
      return true;
    }
  }
  return false;
}

List<String> _strings(Object? value) =>
    value is List ? [for (final item in value) item.toString()] : <String>[];

Map<String, dynamic> _mapOf(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

void applyAiGuardConfig(Map rawConfig) {
  rawConfig['mode'] = 'rule';
  rawConfig['ipv6'] = false;
  rawConfig['proxy-groups'] = [
    if (rawConfig['proxy-groups'] case final List groups)
      for (final group in groups)
        if (!(group is Map && group['name'] == aiGuardGroupName)) group,
    aiGuardGroup(),
  ];

  final dns = _mapOf(rawConfig['dns']);
  dns['enable'] = true;
  dns['ipv6'] = false;
  dns['enhanced-mode'] = 'fake-ip';
  dns['fake-ip-range'] ??= '198.18.0.1/16';
  final filter = _strings(dns['fake-ip-filter']);
  dns['fake-ip-filter'] = switch (dns['fake-ip-filter-mode']) {
    'whitelist' => [
      ...filter,
      for (final domain in aiGuardDomains)
        if (!filter.contains('+.$domain')) '+.$domain',
    ],
    'rule' => [
      for (final domain in aiGuardDomains) 'DOMAIN-SUFFIX,$domain,fake-ip',
      ...filter,
    ],
    _ => [
      for (final pattern in filter)
        if (!coversAiDomain(pattern)) pattern,
    ],
  };
  final policyKey = [
    for (final domain in aiGuardDomains) '+.$domain',
  ].join(',');
  final through = Uri.encodeComponent(aiGuardGroupName);
  dns['nameserver-policy'] = {
    policyKey: [for (final server in _guardDnsServers) '$server#$through'],
    for (final MapEntry(:key, :value) in _mapOf(
      dns['nameserver-policy'],
    ).entries)
      if (key != policyKey) key: value,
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
        if (!coversAiDomain(pattern)) pattern,
    ];
  }
  rawConfig['sniffer'] = sniffer;
}
