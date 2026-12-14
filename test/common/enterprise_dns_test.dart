import 'dart:convert';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/enterprise_dns.dart';
import 'package:fl_clash/common/task.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

const _work = EnterpriseDns(
  enabled: true,
  domains: ['corp.example', 'office.test'],
  servers: ['10.1.0.53', '172.17.1.53'],
  interfaceName: 'utun7',
);

const _dns = {
  'enable': true,
  'enhanced-mode': 'fake-ip',
  'nameserver': ['9.9.9.9'],
  'nameserver-policy': {'db.corp.example': '9.9.9.9'},
  'direct-nameserver': ['8.8.8.8'],
  'proxy-server-nameserver': ['1.1.1.1'],
  'fake-ip-filter': ['+.test.example'],
};

Future<YamlMap> _profile({
  EnterpriseDns config = _work,
  bool isMacOS = true,
  bool safeMode = false,
  bool guard = false,
  Set<String>? outbounds,
  Map<String, dynamic> dns = _dns,
}) async {
  final profile = await makeRealProfileTask(
    MakeRealProfileState(
      profilesPath: '/profiles',
      profileId: 1,
      rawConfig: {
        'dns': dns,
        'hosts': <String, dynamic>{
          '10.1.0.53': '9.9.9.9',
          'web.example': '192.0.2.1',
        },
        'rules': ['MATCH,REJECT'],
        'rule-providers': {
          'flclash-enterprise': {
            'type': 'inline',
            'behavior': 'domain',
            'payload': ['+.public.example'],
          },
        },
      },
      realPatchConfig: PatchClashConfig(enterpriseDns: config),
      appendSystemDns: true,
      proxyGroups: const [],
      addedRules: const [],
      rules: const [],
      defaultUA: 'FlClash-Test',
      isMacOS: isMacOS,
      safeMode: safeMode,
      aiGuard: guard,
      outboundNames: outbounds,
    ),
  );
  return loadYaml(profile.yaml) as YamlMap;
}

void main() {
  test('enterprise DNS is off by default and re-applied across profiles', () {
    expect(PatchClashConfig.fromJson({}).enterpriseDns.enabled, isFalse);
    const patch = PatchClashConfig(enterpriseDns: _work);
    final restored = PatchClashConfig.fromJson(jsonDecode(jsonEncode(patch)));
    expect(restored.enterpriseDns, _work);
    expect(restored.setupOnly, isNot(defaultClashConfig.setupOnly));
  });

  test('only private IPs and specific non-AI suffixes are accepted', () {
    for (final domain in ['*.test', 'com', '1.2.3.4', 'a..b', 'a.b,DIRECT']) {
      expect(
        enterpriseDnsIssue(_work.copyWith(domains: [domain])),
        EnterpriseDnsIssue.domain,
      );
    }
    for (final domain in [
      'openai.com',
      'api.claude.ai',
      'app.claudemcpcontent.com',
      'claudemcpclient.com',
      'mintlify.site',
      'auth0.com',
      ...aiGuardExactHosts,
    ]) {
      expect(
        enterpriseDnsIssue(_work.copyWith(domains: [domain])),
        EnterpriseDnsIssue.protectedDomain,
      );
    }
    expect(
      enterpriseDnsIssue(
        _work.copyWith(
          domains: [
            'cc98.org',
            'zju.edu.cn',
            'corp.auth0.com',
            'docs.mintlify.site',
            'sub.anthropic.auth0.com',
          ],
        ),
      ),
      isNull,
    );
    for (final server in [
      '10.0.0.1',
      '192.168.0.1',
      '172.31.0.1',
      '100.64.0.1',
    ]) {
      expect(enterpriseDnsIssue(_work.copyWith(servers: [server])), isNull);
    }
    for (final server in [
      '8.8.8.8',
      '127.0.0.1',
      '10.0.0.2#DIRECT',
      '198.18.0.2',
      '172.32.0.1',
    ]) {
      expect(
        enterpriseDnsIssue(_work.copyWith(servers: [server])),
        EnterpriseDnsIssue.server,
      );
    }
    for (final name in ['', 'DIRECT', 'en0#RULES', 'utun1&foo=1']) {
      expect(
        enterpriseDnsIssue(_work.copyWith(interfaceName: name)),
        EnterpriseDnsIssue.interface,
      );
    }
  });

  test(
    'private DNS has an isolated first matcher without modifying the subscription',
    () async {
      final config = await _profile(guard: true);
      final dns = config['dns'];
      expect(config['hosts']['10.1.0.53'], '10.1.0.53');
      expect(config['hosts']['web.example'], '192.0.2.1');
      final policies = dns['nameserver-policy'] as YamlMap;
      const key = 'rule-set:flclash-enterprise-2';
      expect(policies.keys.first, key);
      expect(policies[key], [
        'udp://10.1.0.53#utun7',
        'udp://172.17.1.53#utun7',
      ]);
      expect(policies['db.corp.example'], '9.9.9.9');
      expect(policies.keys, contains(contains('+.chatgpt.com')));
      expect(dns['proxy-server-nameserver-policy'][key], policies[key]);
      expect(dns['direct-nameserver-follow-policy'], isTrue);
      expect(dns['nameserver'], ['9.9.9.9', 'system://']);
      expect(dns['fake-ip-filter'], [
        '+.test.example',
        '+.corp.example',
        '+.office.test',
      ]);
      final providers = config['rule-providers'];
      expect(providers['flclash-enterprise']['payload'], ['+.public.example']);
      expect(providers['flclash-enterprise-2']['payload'], [
        '+.corp.example',
        '+.office.test',
      ]);
      expect(config['rules'], [
        ...aiGuardRules(),
        'RULE-SET,flclash-enterprise-2,DIRECT',
        'MATCH,REJECT',
      ]);
    },
  );

  test(
    'unavailable or conflicting settings never route queries to a proxy',
    () async {
      for (final profile in [
        await _profile(outbounds: {'utun7'}),
        await _profile(config: _work.copyWith(servers: ['8.8.8.8'])),
      ]) {
        expect(
          profile['dns']['nameserver-policy']['rule-set:flclash-enterprise-2'],
          ['rcode://refused'],
        );
        expect(profile['rules'].first, 'RULE-SET,flclash-enterprise-2,REJECT');
      }
    },
  );

  test(
    'rule and whitelist fake-IP profiles use real IPs for work names',
    () async {
      final rule = await _profile(
        dns: {
          ..._dns,
          'fake-ip-filter-mode': 'rule',
          'fake-ip-filter': ['MATCH,fake-ip'],
        },
      );
      expect(rule['dns']['fake-ip-filter'], [
        'RULE-SET,flclash-enterprise-2,real-ip',
        'MATCH,fake-ip',
      ]);
      final whitelist = await _profile(
        dns: {
          ..._dns,
          'fake-ip-filter-mode': 'whitelist',
          'fake-ip-filter': [
            '+.example',
            'geosite:cn,private',
            'rule-set:flclash-enterprise',
          ],
        },
      );
      expect(whitelist['dns']['fake-ip-filter-mode'], 'rule');
      expect(whitelist['dns']['fake-ip-filter'], [
        'RULE-SET,flclash-enterprise-2,real-ip',
        'GEOSITE,cn,fake-ip',
        'GEOSITE,private,fake-ip',
        'RULE-SET,flclash-enterprise,fake-ip',
        'RULE-SET,flclash-fake-ip,fake-ip',
        'MATCH,real-ip',
      ]);
      expect(whitelist['rule-providers']['flclash-fake-ip']['payload'], [
        '+.example',
      ]);
    },
  );

  test(
    'disabling, safe mode, or a different platform leaves no private rules',
    () async {
      for (final profile in [
        await _profile(config: _work.copyWith(enabled: false)),
        await _profile(isMacOS: false),
        await _profile(safeMode: true),
      ]) {
        expect(profile['dns']['nameserver-policy'], _dns['nameserver-policy']);
        expect(profile['hosts']['10.1.0.53'], '9.9.9.9');
        expect(profile['dns']['fake-ip-filter'], _dns['fake-ip-filter']);
        expect(profile['rules'], ['MATCH,REJECT']);
        expect(profile['rule-providers'], hasLength(1));
      }
    },
  );
}
