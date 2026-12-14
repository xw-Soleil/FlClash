import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

const _profile = <String, dynamic>{
  'mode': 'global',
  'ipv6': true,
  'proxies': [
    {'name': 'us', 'type': 'socks5', 'server': '127.0.0.1', 'port': 1080},
  ],
  'proxy-groups': [
    {
      'name': '🤖 AI 服务',
      'type': 'select',
      'proxies': ['us', 'DIRECT'],
    },
  ],
  'rules': ['RULE-SET,anthropic,🤖 AI 服务', 'MATCH,DIRECT'],
  'dns': {
    'enable': true,
    'enhanced-mode': 'redir-host',
    'nameserver': ['223.5.5.5'],
    'fake-ip-filter': ['+.lan', '+.claude.ai', '*.openai.com', 'geosite:cn'],
    'nameserver-policy': {
      'geosite:cn': ['223.5.5.5'],
    },
  },
  'sniffer': {
    'enable': false,
    'skip-domain': ['+.push.apple.com', '+.anthropic.com'],
  },
};

Future<YamlMap> _build(
  Map<String, dynamic> rawConfig, {
  bool guard = true,
  bool chain = false,
  bool bypassPrivateRoute = false,
  PatchClashConfig patch = const PatchClashConfig(),
  ProfileOverrides overrides = const ProfileOverrides(),
}) async {
  final result = await makeRealProfileTask(
    MakeRealProfileState(
      profilesPath: '/profiles',
      profileId: 1,
      rawConfig: rawConfig,
      realPatchConfig: patch,
      overrides: overrides,
      bypassPrivateRoute: bypassPrivateRoute,
      appendSystemDns: false,
      proxyGroups: const [],
      rules: const [],
      addedRules: const [],
      defaultUA: 'FlClash-Test',
      aiGuard: guard,
      aiChain: chain,
    ),
  );
  return loadYaml(result.yaml) as YamlMap;
}

void main() {
  test('AI traffic keeps to the guard group, which holds no direct way out, '
      'and the rest of the profile is left as it was', () async {
    final config = await _build(_profile);
    final groups = config['proxy-groups'] as YamlList;
    final rules = (config['rules'] as YamlList).cast<String>();

    expect(groups.first['name'], '🤖 AI 服务');
    expect(groups.last, aiGuardGroup());
    expect(groups.last['empty-fallback'], 'REJECT');
    expect(groups.last['exclude-type'], contains('Direct'));
    expect(rules.first, 'DOMAIN-SUFFIX,anthropic.com,$aiGuardGroupName');
    expect(
      rules,
      containsAll([
        'DOMAIN-SUFFIX,claude.ai,$aiGuardGroupName',
        'DOMAIN-SUFFIX,chatgpt.com,$aiGuardGroupName',
        'PROCESS-NAME,claude,$aiGuardGroupName',
        r'PROCESS-PATH-REGEX,/node_modules/@anthropic-ai/claude-code/bin/claude\.exe$,' +
            aiGuardGroupName,
        r'PROCESS-PATH-REGEX,/Claude\.app/Contents/,' + aiGuardGroupName,
        r'PROCESS-PATH-REGEX,/ChatGPT\.app/Contents/,' + aiGuardGroupName,
      ]),
    );
    expect(rules.sublist(aiGuardRules().length), _profile['rules']);
    expect(rules.where((rule) => rule.endsWith(',DIRECT')), ['MATCH,DIRECT']);
    expect((config['mode'], config['ipv6']), ('rule', false));
    expect(config['find-process-mode'], 'strict');
  });

  test('Claude MCP suffixes and dedicated tenants have precise routes', () {
    final rules = aiGuardRules();
    for (final domain in ['claudemcpclient.com', 'claudemcpcontent.com']) {
      expect(rules, contains('DOMAIN-SUFFIX,$domain,$aiGuardGroupName'));
      expect(matchesAiGuardHost('app.$domain'), isTrue);
    }
    for (final host in [
      'anthropic.auth0.com',
      'anthropic-com.ghost.io',
      'anthropic.com.cdn.cloudflare.net',
      'servd-anthropic-website.b-cdn.net',
      'claude-code.mintlify.site',
    ]) {
      expect(rules, contains('DOMAIN,$host,$aiGuardGroupName'));
      expect(matchesAiGuardHost(host), isTrue);
      expect(matchesAiGuardHost('other.$host'), isFalse);
    }
    for (final host in [
      'other.mintlify.site',
      'other.auth0.com',
      'other.ghost.io',
      'other.cdn.cloudflare.net',
      'other.b-cdn.net',
      'a.nel.cloudflare.com',
      'notclaudemcpclient.com',
    ]) {
      expect(matchesAiGuardHost(host), isFalse, reason: host);
    }
    expect(rules.where((rule) => rule.startsWith('DOMAIN-KEYWORD,')), isEmpty);
    final pathRule = aiGuardProcessRules.singleWhere(
      (rule) => rule.contains('ChatGPT'),
    );
    final matcher = RegExp(pathRule.split(',').last);
    expect(
      matcher.hasMatch('/Applications/ChatGPT.app/Contents/MacOS/ChatGPT'),
      isTrue,
    );
    expect(
      matcher.hasMatch('/Applications/MyChatGPT.app/Contents/helper'),
      isFalse,
    );
    expect(
      matcher.hasMatch('/Applications/Google Chrome.app/Contents/ChatGPT'),
      isFalse,
    );
  });

  test('only a strict chain replaces a conflicting selector with REJECT and '
      'backs up every guarded rule before any subscription rule', () async {
    final profile = {
      ..._profile,
      'proxy-groups': [
        ..._profile['proxy-groups'] as List,
        {
          'name': aiGuardGroupName,
          'type': 'select',
          'proxies': ['us', 'DIRECT'],
          'include-all': true,
          'empty-fallback': 'DIRECT',
        },
      ],
    };
    final strict = await _build(profile, chain: true);
    final normal = await _build(profile);
    final groups = strict['proxy-groups'] as YamlList;
    expect(groups, hasLength(2));
    expect(groups.last, {
      'name': aiGuardGroupName,
      'type': 'select',
      'proxies': ['REJECT'],
      'empty-fallback': 'REJECT',
    });
    expect(normal['proxy-groups'].last['include-all'], isTrue);

    final shared = [
      for (final domain in aiGuardDomains) 'DOMAIN-SUFFIX,$domain',
      for (final host in aiGuardExactHosts) 'DOMAIN,$host',
      ...aiGuardProcessRules,
    ];
    final guarded = [
      ...shared,
      r'PROCESS-PATH-REGEX,/Codex\.app/Contents/',
      'PROCESS-NAME,codex',
    ];
    expect(strict['rules'], [
      for (final rule in guarded) '$rule,$aiGuardGroupName',
      for (final rule in guarded) '$rule,REJECT',
      ..._profile['rules'] as List,
    ]);
    expect(normal['rules'], [
      for (final rule in shared) '$rule,$aiGuardGroupName',
      ..._profile['rules'] as List,
    ]);
  });

  test('only a strict chain prevents profiles and overrides from narrowing '
      'TUN routes and DNS capture', () async {
    const profile = {
      'interface-name': 'utun9',
      'external-controller-unix': '/tmp/controller',
      'tun': {
        'enable': false,
        'auto-route': false,
        'auto-detect-interface': false,
        'strict-route': false,
        'dns-mode': 'disabled',
        'dns-hijack': [],
        'route-address': ['10.0.0.0/8'],
        'route-address-set': ['local'],
        'route-exclude-address-set': ['global'],
        'inet4-route-address': ['10.0.0.0/8'],
        'inet6-route-exclude-address': ['::/0'],
        'exclude-interface': ['en0'],
        'include-uid-range': ['1:5'],
        'exclude-dst-port': [443],
        'exclude-src-port-range': ['1:65535'],
        'file-descriptor': 42,
      },
      'listeners': [
        {'type': 'tun', 'name': 'second', 'auto-route': true},
        {'type': 'http', 'name': 'service', 'port': 8123},
      ],
      'tunnels': ['tcp,127.0.0.1:8124,chatgpt.com:443,DIRECT'],
      'dns': {'enable': true, 'fake-ip-range': '10.0.0.1/16'},
    };
    const patch = PatchClashConfig(
      tun: Tun(enable: true, device: 'utun5', stack: TunStack.mixed),
      interfaceNameMode: InterfaceNameMode.follow,
      externalController: ExternalControllerStatus.open,
      secret: 'test',
    );
    const overrides = ProfileOverrides(
      tun: ProfileTun(
        mtu: 1420,
        routeExcludeAddress: ['0.0.0.0/0'],
        includeInterface: ['lo0'],
        dnsHijack: ['127.0.0.1:53'],
      ),
      tunOverrideKeys: {
        TunOverrideKey.mtu,
        TunOverrideKey.routeExcludeAddress,
        TunOverrideKey.includeInterface,
        TunOverrideKey.dnsHijack,
      },
    );
    for (final bypass in [false, true]) {
      final strict = await _build(
        profile,
        chain: true,
        patch: patch,
        overrides: overrides,
        bypassPrivateRoute: bypass,
      );
      expect(strict['tun'], {
        'enable': true,
        'device': 'utun5',
        'stack': 'mixed',
        'mtu': 1420,
        'auto-route': true,
        'auto-detect-interface': true,
        'strict-route': true,
        'dns-hijack': ['any:53'],
        'dns-mode': 'native',
        if (bypass) 'route-exclude-address': privateRouteAddress,
      });
      expect(strict['listeners'], isEmpty);
      expect(strict['tunnels'], isEmpty);
      expect(strict['dns']['fake-ip-range'], '198.18.0.1/16');
      expect(strict['interface-name'], '');
      expect(strict['find-process-mode'], 'always');
      expect(strict['external-controller'], '');
      expect(strict['external-controller-unix'], '');
    }
    final normal = await _build(profile, patch: patch, overrides: overrides);
    expect(normal['tun']['route-exclude-address'], ['0.0.0.0/0']);
    expect(normal['tun']['dns-hijack'], ['127.0.0.1:53']);
    expect(normal['tun']['dns-mode'], 'disabled');
    expect(normal['dns']['fake-ip-range'], '10.0.0.1/16');
    expect(normal['interface-name'], 'utun9');
    expect(normal['listeners'], profile['listeners']);
    expect(normal['tunnels'], profile['tunnels']);
    expect(normal['find-process-mode'], 'strict');
    expect(normal['external-controller'], ExternalControllerStatus.open.value);
  });

  test('strict routing strips host overrides and aliases on either side of '
      'a protected domain without disturbing local records', () async {
    const retained = {
      'intranet.example': ['10.0.0.2', '10.0.0.3'],
      '*.corp.example': '10.0.0.4',
      'printer.lan': 'printer.corp.example',
      'near-match.example': 'notopenai.com',
      'openai.com.example': '192.0.2.1',
      'auth0.com': '192.0.2.1',
      'other.mintlify.site': '192.0.2.1',
      'child.anthropic.auth0.com': '192.0.2.1',
    };
    const hosts = {
      ...retained,
      'chatgpt.com': 'unrelated.example',
      '+.CLAUDE.AI': '192.0.2.2',
      '*.anthropic.com': ['192.0.2.3', '192.0.2.4'],
      '.google.com': '192.0.2.5',
      'api.*.com': '192.0.2.6',
      '+.*': '192.0.2.7',
      'alias.example': 'OPENAI.COM.',
      'other-alias.example': ['api.claude.ai'],
      'login-alias.example': 'ANTHROPIC.AUTH0.COM.',
      'claude-code.mintlify.site': '192.0.2.4',
      '*.auth0.com': '192.0.2.5',
      '+.anthropic.*.com': '192.0.2.6',
    };
    const patch = PatchClashConfig(
      hosts: {'api.chatgpt.com': '192.0.2.8', 'local.example': 'chatgpt.com'},
    );
    final strict = await _build(
      {
        'hosts': {...hosts},
      },
      chain: true,
      patch: patch,
    );
    expect(strict['hosts'], retained);
    final normal = await _build({
      'hosts': {...hosts},
    });
    expect(normal['hosts'], hosts);
  });

  test('a blocked chain cannot grant itself TUN authorization', () {
    final config = <String, dynamic>{'tun': const Tun().coreJson};
    applyAiGuardConfig(config, strict: true);
    expect(config['tun']['enable'], isFalse);
    expect(config['tun']['auto-detect-interface'], isTrue);
    expect(config['tun']['dns-hijack'], ['any:53']);
    expect(config['tun']['dns-mode'], 'native');
  });

  test('only a strict chain disables HTTP/3 for DNS while both guard modes '
      'prioritize protected resolvers over the subscription', () async {
    final policyKey = [
      for (final domain in aiGuardDomains) '+.$domain',
      ...aiGuardExactHosts,
    ].join(',');
    final profile = {
      ..._profile,
      'dns': {
        ..._profile['dns'] as Map,
        'prefer-h3': true,
        'nameserver-policy': {
          '+.example.org': ['192.0.2.10'],
          policyKey: ['192.0.2.11'],
        },
      },
    };
    for (final chain in [true, false]) {
      final config = await _build(profile, chain: chain);
      final dns = config['dns'] as YamlMap;
      expect(dns['prefer-h3'], !chain);
      expect(dns['enhanced-mode'], 'fake-ip');
      expect(dns['fake-ip-filter'], ['+.lan', 'geosite:cn']);
      final policy = dns['nameserver-policy'] as YamlMap;
      expect(policy.keys.first, policyKey);
      expect(policy[policyKey], isNotEmpty);
      expect(
        policy[policyKey],
        everyElement(
          allOf(
            startsWith('https://'),
            endsWith('#${Uri.encodeComponent(aiGuardGroupName)}'),
          ),
        ),
      );
      expect(policy['+.example.org'], ['192.0.2.10']);
    }
  });

  test('a competing subscription policy cannot replace guarded DNS', () async {
    for (final key in [
      'other.auth0.com,anthropic.auth0.com',
      'api.claudemcpcontent.com',
      '*.claude.ai',
    ]) {
      final config = await _build({
        'rule-providers': {
          'flclash-ai': {
            'type': 'inline',
            'behavior': 'domain',
            'payload': ['+.example.org'],
          },
        },
        'dns': {
          'nameserver-policy': {key: '192.0.2.53'},
          'fake-ip-filter': [
            'auth0.com',
            'other.auth0.com',
            'anthropic.auth0.com',
            '*.mintlify.site',
          ],
        },
        'sniffer': {
          'skip-domain': ['other.auth0.com', 'claude-code.mintlify.site'],
        },
      });
      final dns = config['dns'] as YamlMap;
      final policies = dns['nameserver-policy'] as YamlMap;
      final providers = config['rule-providers'] as YamlMap;
      expect(policies.keys, ['rule-set:flclash-ai-2', key]);
      expect(policies[key], '192.0.2.53');
      expect(
        policies.values.first,
        everyElement(endsWith('#${Uri.encodeComponent(aiGuardGroupName)}')),
      );
      expect(providers['flclash-ai']['payload'], ['+.example.org']);
      expect(providers['flclash-ai-2']['payload'], [
        for (final domain in aiGuardDomains) '+.$domain',
        ...aiGuardExactHosts,
      ]);
      expect(dns['fake-ip-filter'], ['auth0.com', 'other.auth0.com']);
      expect(config['sniffer']['skip-domain'], ['other.auth0.com']);
    }
  });

  test(
    'AI names never reach a local resolver: fake-ip for them, resolvers '
    'through the guard group, and sniffing that sees past an address',
    () async {
      final config = await _build(_profile);
      final dns = config['dns'] as YamlMap;
      final sniffer = config['sniffer'] as YamlMap;
      final policy = dns['nameserver-policy'] as YamlMap;

      expect(
        (dns['enable'], dns['ipv6'], dns['enhanced-mode']),
        (true, false, 'fake-ip'),
      );
      expect(dns['fake-ip-filter'], ['+.lan', 'geosite:cn']);
      expect(policy.keys.first, contains('+.claude.ai'));
      expect(
        policy.values.first,
        everyElement(endsWith('#${Uri.encodeComponent(aiGuardGroupName)}')),
      );
      expect(policy['geosite:cn'], ['223.5.5.5']);
      expect((sniffer['enable'], sniffer['parse-pure-ip']), (true, true));
      expect((sniffer['sniff'] as YamlMap).keys, containsAll(['TLS', 'HTTP']));
      expect(sniffer['skip-domain'], ['+.push.apple.com']);
    },
  );

  test('a whitelist or rule filter gets the AI names in, and a profile that '
      'already has the guard group keeps only one', () async {
    Future<List<Object?>> filterOf(String mode) async {
      final config = await _build({
        'dns': {
          'fake-ip-filter-mode': mode,
          'fake-ip-filter': ['+.example.com'],
        },
      });
      return (config['dns']['fake-ip-filter'] as YamlList).toList();
    }

    expect(
      await filterOf('whitelist'),
      containsAll([
        '+.claude.ai',
        '+.claudemcpcontent.com',
        ...aiGuardExactHosts,
      ]),
    );
    expect(
      await filterOf('rule'),
      containsAllInOrder([
        'DOMAIN-SUFFIX,anthropic.com,fake-ip',
        'DOMAIN,claude-code.mintlify.site,fake-ip',
        '+.example.com',
      ]),
    );
    final config = await _build({
      'proxy-groups': [aiGuardGroup()],
    });
    expect(config['proxy-groups'], hasLength(1));
  });

  test('a profile is untouched while the guard is off', () async {
    final config = await _build(_profile, guard: false);

    expect(config['proxy-groups'], hasLength(1));
    expect(config['rules'], _profile['rules']);
    expect(config['dns']['enhanced-mode'], 'redir-host');
  });

  test('a filter entry covers an AI domain by suffix, parent or wildcard '
      'and leaves geosite, rule sets and other names alone', () {
    for (final pattern in [
      'claude.ai',
      '+.anthropic.com',
      '.openai.com',
      '*.chatgpt.com',
      'api.anthropic.com',
      '+.com',
      'claude.*',
      'mintlify.site',
      'anthropic.auth0.com',
      '+.auth0.com',
      '*.auth0.com',
    ]) {
      expect(coversAiDomain(pattern), isTrue, reason: pattern);
    }
    for (final pattern in [
      '+.lan',
      'geosite:anthropic',
      'rule-set:ai',
      'notclaude.ai',
      'other.auth0.com',
      'child.anthropic.auth0.com',
      'example.com',
      '',
    ]) {
      expect(coversAiDomain(pattern), isFalse, reason: pattern);
    }
  });
}
