import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:flutter_test/flutter_test.dart';

const _core = (
  tun: true,
  ipv6Off: true,
  device: 'utun7',
  resolvers: ['198.18.0.2'],
);
const _tun = '''
resolver #1
  nameserver[0] : 198.18.0.2
  flags    : Supplemental, Request A records
  reach    : 0x00000002 (Reachable)
  order    : 1
''';
const _lan = '''
resolver #2
  search domain[0] : office.test
  nameserver[0] : 192.0.2.21
  nameserver[1] : 192.0.2.22
  if_index : 15 (en0)
  flags    : Request A records
  reach    : 0x00000002 (Reachable)
  order    : 200000
''';
const _routes = {
  '198.18.0.2': 'utun7',
  '192.0.2.21': 'en0',
  '192.0.2.22': 'en0',
};

MacDnsPath _path(
  String config, {
  Map<String, String?> routes = _routes,
  CoreNetworkSnapshot? core = _core,
}) => MacDnsPath(core: core, routes: routes, plan: parseMacDnsPlan(config));

String _scope(String block, String domain) =>
    block.replaceFirst('  nameserver', '  domain   : $domain\n  nameserver');

void main() {
  test('a reachable preferred tunnel can coexist with secondary LAN DNS', () {
    for (final config in ['$_tun$_lan', '$_lan$_tun']) {
      final path = _path(config);
      expect(path.verified, isTrue);
      expect(path.hasSecondary, isTrue);
      expect(path.probeServer, '198.18.0.2');
      expect(path.uncertain, isFalse);
      expect(path.detail, contains('198.18.0.2 → utun7 (order=1)'));
      expect(
        path.detail,
        contains('\n192.0.2.21, 192.0.2.22 → en0 (order=200000)'),
      );
      expect(path.detail, isNot(contains('office.test')));
      expect(macDnsResolvers(config), _routes.keys.toSet());
    }
  });

  test('competing preferred servers are all checked even within a block', () {
    for (final config in [
      '$_tun${_lan.replaceFirst('200000', '1')}',
      '${_tun.replaceFirst(': 1\n', ': 300000\n')}$_lan',
      '$_tun  nameserver[1] : 192.0.2.21\n$_lan',
    ]) {
      final path = _path(config);
      expect(path.uncertain, isFalse);
      expect(path.verified, isFalse);
      expect(path.hasSecondary, isFalse);
    }
  });

  test('ambiguous or unusable preferred configurations stay unverified', () {
    for (final config in [
      '${_tun.replaceFirst('order', 'missing')}$_lan',
      '$_tun${_lan.replaceFirst('200000', 'unknown')}',
      '${_tun.replaceFirst('0x00000002', '0x00000000')}$_lan',
      '${_tun.replaceFirst('0x00000002', '0x00000006')}$_lan',
      '${_tun.replaceFirst('reach', 'missing')}$_lan',
      '${_tun.replaceFirst('Request A', 'Request AAAA')}$_lan',
      '$_tun  port : 5353\n$_lan',
      '$_tun  nameserver[1] : invalid\n$_lan',
      '$_tun  if_index : 8 (utun5)\n$_lan',
      '$_tun  if_index : 8 (?)\n$_lan',
      '$_tun${_lan.replaceFirst('Request A', 'Request AAAA')}',
    ]) {
      final path = _path(config);
      expect(path.uncertain, isTrue, reason: config);
      expect(path.verified, isFalse, reason: config);
    }
  });

  test('an exact or more specific DNS rule wins over the default order', () {
    for (final domain in [
      'CLAUDE.AI.',
      'api.openai.com',
      'com',
      'example.com',
      '.anthropic.com',
    ]) {
      final path = _path('$_tun${_scope(_lan, domain)}');
      expect(path.verified, isFalse, reason: domain);
      expect(path.uncertain, isFalse);
    }
    final blocked = _path(
      '$_tun${_scope(_tun, 'openai.com')}${_scope(_lan, 'api.openai.com')}',
    );
    expect(blocked.verified, isFalse);
    expect(blocked.detail, contains('*.openai.com'));
    expect(blocked.detail, isNot(contains('api.openai.com')));
  });

  test('priority compares only peers within the longest matching suffix', () {
    final same = _path(
      '$_tun${_scope(_lan, 'claude.ai')}${_scope(_tun, 'Claude.AI.')}',
    );
    expect(same.verified, isTrue);
    expect(same.hasSecondary, isTrue);
    final specific = _path(
      '$_tun${_scope(_lan, 'ai')}${_scope(_tun, 'claude.ai')}',
    );
    expect(specific.verified, isTrue);
  });

  test('split DNS checks MCP and the exact tenants on shared hosts', () {
    for (final scope in [
      'app.claudemcpclient.com',
      'claude-code.mintlify.site',
      'auth0.com',
    ]) {
      final path = _path('$_tun${_scope(_lan, scope)}');
      expect(path.uncertain, isFalse, reason: scope);
      expect(path.verified, isFalse, reason: scope);
    }
    for (final scope in ['other.auth0.com', 'sub.claude-code.mintlify.site']) {
      final path = _path(
        '$_tun${_scope(_lan, scope)}',
        routes: {'198.18.0.2': 'utun7'},
      );
      expect(path.verified, isTrue, reason: scope);
    }
  });

  test('unrelated split, scoped, and service-specific DNS are excluded', () {
    final config =
        '''
$_tun
${_scope(_lan, 'company.test')}
${_scope(_lan, 'myclaude.ai')}
${_scope(_lan, 'local')}
${_lan.replaceFirst('Request', 'Scoped, Request')}
DNS configuration (for service-specific queries)
$_lan
DNS configuration (for scoped queries)
$_lan
''';
    final path = _path(config, routes: {'198.18.0.2': 'utun7'});
    expect(path.verified, isTrue);
    expect(path.hasSecondary, isFalse);
    expect(macDnsResolvers(config), {'198.18.0.2'});
  });

  test('dual-stack resolver routes and DNS record types are independent', () {
    final config = '$_tun$_lan'
        .replaceFirst('198.18.0.2', '2001:db8::2')
        .replaceFirst('192.0.2.22', '2001:db8::3')
        .replaceAll(
          'Request A records',
          'Request A records, Request AAAA records',
        );
    final path = _path(
      config,
      core: (
        tun: true,
        ipv6Off: false,
        device: 'utun2',
        resolvers: ['2001:db8::2'],
      ),
      routes: {
        '2001:db8::2': 'utun2',
        '192.0.2.21': 'en0',
        '2001:db8::3': 'en0',
      },
    );
    expect(path.verified, isTrue);
    expect(path.hasSecondary, isTrue);
    expect(path.probeServer, isNull);
  });

  test(
    'the manual A probe uses only the preferred tunnel DNS for its host',
    () {
      final scoped = _scope(
        _tun,
        'example.com',
      ).replaceFirst('198.18.0.2', '192.0.2.1');
      final path = _path(
        '$_tun$_lan$scoped',
        routes: {..._routes, '192.0.2.1': 'utun7'},
        core: (
          tun: true,
          ipv6Off: true,
          device: 'utun7',
          resolvers: ['198.18.0.2', '192.0.2.1'],
        ),
      );
      expect(path.probeServer, '192.0.2.1');
      final aaaa = _path(
        _tun.replaceFirst('Request A', 'Request AAAA'),
        routes: {'198.18.0.2': 'utun7'},
      );
      expect(aaaa.probeServer, isNull);
      const invalid = MacDnsPath(
        core: (
          tun: true,
          ipv6Off: true,
          device: 'utun7',
          resolvers: ['invalid'],
        ),
        routes: {'invalid': 'utun7'},
      );
      expect(invalid.probeServer, isNull);
    },
  );

  test('only the active core DNS addresses on its own interface count', () {
    const config = '$_tun$_lan';
    for (final path in [
      _path(config, core: null),
      _path(
        config,
        core: (
          tun: false,
          ipv6Off: true,
          device: 'utun7',
          resolvers: ['198.18.0.2'],
        ),
      ),
      _path(
        config,
        core: (
          tun: true,
          ipv6Off: true,
          device: 'utun7',
          resolvers: ['198.18.0.3'],
        ),
      ),
      _path(config, routes: {..._routes, '198.18.0.2': 'utun8'}),
      _path(config, routes: {..._routes, '198.18.0.2': null}),
      _path(config, routes: {..._routes, '192.0.2.21': null}),
      _path(config, routes: {'198.18.0.2': 'utun7'}),
      _path(config, routes: {..._routes, '192.0.2.1': 'en0'}),
      _path(
        config.replaceFirst('15 (en0)', '15 (utun8)'),
        routes: {..._routes, '192.0.2.21': 'utun8', '192.0.2.22': 'utun8'},
      ),
      const MacDnsPath(core: _core, routes: _routes),
    ]) {
      expect(path.verified, isFalse, reason: path.detail);
      expect(path.hasSecondary, isFalse);
      expect(path.probeServer, isNull);
    }
  });

  test('malformed, incomplete and oversized resolver sets fail closed', () {
    for (final config in [
      '',
      'No DNS configuration available',
      _scope(_tun, 'claude.ai'),
      '$_tun${List.generate(12, (i) => '  nameserver[${i + 1}] : 192.0.2.${i + 1}').join('\n')}',
    ]) {
      expect(macDnsResolvers(config), isEmpty);
      final path = _path(config, routes: const {});
      expect(path.uncertain, isTrue);
      expect(path.verified, isFalse);
    }
  });
}
