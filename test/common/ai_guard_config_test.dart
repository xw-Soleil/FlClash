import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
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
}) async {
  final result = await makeRealProfileTask(
    MakeRealProfileState(
      profilesPath: '/profiles',
      profileId: 1,
      rawConfig: rawConfig,
      realPatchConfig: const PatchClashConfig(),
      appendSystemDns: false,
      proxyGroups: const [],
      rules: const [],
      addedRules: const [],
      defaultUA: 'FlClash-Test',
      aiGuard: guard,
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
        r'PROCESS-PATH-REGEX,/Claude\.app/Contents/,' + aiGuardGroupName,
      ]),
    );
    expect(rules.sublist(aiGuardRules().length), _profile['rules']);
    expect(rules.where((rule) => rule.endsWith(',DIRECT')), ['MATCH,DIRECT']);
    expect((config['mode'], config['ipv6']), ('rule', false));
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

    expect(await filterOf('whitelist'), contains('+.claude.ai'));
    expect(
      await filterOf('rule'),
      containsAllInOrder([
        'DOMAIN-SUFFIX,anthropic.com,fake-ip',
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
    ]) {
      expect(coversAiDomain(pattern), isTrue, reason: pattern);
    }
    for (final pattern in [
      '+.lan',
      'geosite:anthropic',
      'rule-set:ai',
      'notclaude.ai',
      'example.com',
      '',
    ]) {
      expect(coversAiDomain(pattern), isFalse, reason: pattern);
    }
  });
}
