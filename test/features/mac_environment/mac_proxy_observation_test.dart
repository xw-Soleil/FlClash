import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:test/test.dart';

const _processes = '''
  10 /Applications/FlClash.app/Contents/MacOS/FlClash
  11 /Applications/FlClash.app/Contents/MacOS/FlClashCore
  21 /Library/PrivilegedHelperTools/clash-verge-service
  22 /Library/PrivilegedHelperTools/easyai-helper
  23 /usr/local/bin/tailscaled
  24 /usr/bin/other
''';

String _listener(
  int pid, {
  String bind = '127.0.0.1.9753',
  String proto = 'tcp4',
}) => '$proto  0 0 $bind  *.* LISTEN 0 0 131072 131072 $pid 0 00182 00000000\n';

String _tun(int pid) =>
    'kctl 0 0 123 321 8388608 524288 $pid 0 00182 0 0 0 0 1 0 0 8 5 com.apple.net.utun_control\n';

String _proxy({
  String scheme = 'HTTP',
  String host = '127.0.0.1',
  int port = 9753,
}) =>
    '''
<dictionary> {
  ExceptionsList : <array> {
    0 : *.local
  }
  ${scheme}Enable : 1
  ${scheme}Proxy : $host
  ${scheme}Port : $port
}
''';

void main() {
  test('recognizes the Guard app as the local proxy owner', () {
    final observed = parseMacProxyObservation(
      processes:
          '10 /Applications/FlClash Guard.app/Contents/MacOS/FlClash Guard',
      sockets: _listener(10),
      systemProxy: _proxy(),
    );
    expect(observed.available, isTrue);
    expect(observed.processes, isEmpty);
    expect(observed.conflicts, isEmpty);
  });

  test(
    'background services alone do not compete with the active FlClash listener',
    () {
      final observed = parseMacProxyObservation(
        processes: _processes,
        sockets:
            '${_listener(11)}${_tun(11)}${_tun(23)}${_listener(21, bind: '*.12999')}',
        systemProxy: _proxy(),
      );
      expect(observed.available, isTrue);
      expect(observed.helpers, ['Clash Verge', 'easyAI']);
      expect(observed.conflicts, isEmpty);
    },
  );

  test('identifies whole process names and groups aliases by product', () {
    final observed = parseMacProxyObservation(
      processes: '''$_processes
  31 /Applications/Clash Verge.app/Contents/MacOS/Clash Verge
  32 /bin/verge-mihomo-alpha
  33 /bin/ClashX
  34 /bin/ClashX Pro
  35 /bin/easyai-engine
  36 /bin/easyAI
  37 /bin/mihomo
  38 /bin/sing-box
  39 /bin/Surge
  40 /bin/Stash
  41 /bin/v2ray
  42 /bin/xray
  43 /bin/not-mihomo
  44 /bin/CLASH-VERGE-SERVICE
''',
      sockets: _listener(11),
      systemProxy: _proxy(),
    );
    expect(observed.helpers, isEmpty);
    expect(observed.possible, [
      'Clash Verge',
      'ClashX',
      'ClashX Pro',
      'easyAI',
      'mihomo',
      'sing-box',
      'Stash',
      'Surge',
      'v2ray',
      'xray',
    ]);
    expect(observed.confirmed, isEmpty);
  });

  test('a competing tunnel alone does not prove the proxy was taken over', () {
    final observed = parseMacProxyObservation(
      processes: _processes,
      sockets: '${_listener(11)}${_tun(21)}',
      systemProxy: _proxy(),
    );
    expect(observed.helpers, ['easyAI']);
    expect(observed.possible, ['Clash Verge']);
    expect(observed.confirmed, isEmpty);
  });

  test('an enabled loopback proxy is attributed by address, port, and PID', () {
    for (final (scheme, host, bind, proto) in [
      ('HTTP', '127.0.0.1', '*.9753', 'tcp46'),
      ('HTTPS', 'localhost', '127.0.0.1.9753', 'tcp4'),
      ('SOCKS', '[::1]', '::1.9753', 'tcp6'),
    ]) {
      final observed = parseMacProxyObservation(
        processes: '${_processes}25 /bin/easyai-engine\n',
        sockets: _listener(22, bind: bind, proto: proto),
        systemProxy: _proxy(scheme: scheme, host: host),
      );
      expect(observed.available, isTrue);
      expect(observed.confirmed, ['easyAI']);
      expect(observed.helpers, ['Clash Verge']);
      expect(observed.possible, isEmpty);
    }
  });

  test('disabled and per-interface proxies do not imply system takeover', () {
    final observed = parseMacProxyObservation(
      processes: _processes,
      sockets: _listener(22),
      systemProxy: '''
<dictionary> {
  HTTPEnable : 0
  HTTPProxy : 127.0.0.1
  HTTPPort : 9753
  __SCOPED__ : <dictionary> {
    en0 : <dictionary> {
      HTTPEnable : 1
      HTTPProxy : 127.0.0.1
      HTTPPort : 9753
    }
  }
}
''',
    );
    expect(observed.available, isTrue);
    expect(observed.conflicts, isEmpty);
  });

  test('the current proxy for each enabled scheme is checked separately', () {
    final observed = parseMacProxyObservation(
      processes: '${_processes}25 /bin/verge-mihomo\n',
      sockets: '${_listener(11)}${_listener(25, bind: '127.0.0.1.3021')}',
      systemProxy: '''
<dictionary> {
  HTTPEnable : 1
  HTTPProxy : 127.0.0.1
  HTTPPort : 9753
  HTTPSEnable : 1
  HTTPSProxy : 127.0.0.1
  HTTPSPort : 3021
  SOCKSEnable : 1
  SOCKSProxy : 127.0.0.1
  SOCKSPort : 3021
}
''',
    );
    expect(observed.confirmed, ['Clash Verge']);
    expect(observed.helpers, ['easyAI']);
    expect(observed.conflicts, ['Clash Verge']);
    expect(observed.available, isTrue);
  });

  test('unrelated or ambiguous socket evidence cannot confirm ownership', () {
    for (final sockets in [
      _listener(22, bind: '192.0.2.1.9753'),
      _listener(22, bind: '127.0.0.1.1987'),
      _listener(22, bind: '*.9753', proto: 'tcp6'),
      _listener(22).replaceAll('LISTEN', 'ESTABLISHED'),
      _listener(22, proto: 'udp4'),
      _listener(24),
      '${_listener(11)}${_listener(22)}',
      '',
      null,
    ]) {
      final observed = parseMacProxyObservation(
        processes: _processes,
        sockets: sockets,
        systemProxy: _proxy(),
      );
      expect(observed.confirmed, isEmpty);
      expect(observed.available, isFalse);
    }
  });

  test('incomplete or automatic proxy settings are inconclusive', () {
    for (final settings in [
      null,
      '',
      'No data',
      '<dictionary> {',
      _proxy().replaceFirst('HTTPEnable : 1', 'HTTPEnable : unknown'),
      _proxy(host: 'proxy.example.com'),
      _proxy(port: 70000),
      _proxy().replaceFirst('}', '}\n  ProxyAutoConfigEnable : 1'),
    ]) {
      final observed = parseMacProxyObservation(
        processes: _processes,
        sockets: _listener(22),
        systemProxy: settings,
      );
      expect(observed.confirmed, isEmpty);
      expect(observed.available, isFalse);
    }
  });

  test('an unverified process scan cannot give a clean bill of health', () {
    final observed = parseMacProxyObservation(
      processes: 'easyai-helper\nclash-verge\nnot-mihomo\nFlClashCore',
      sockets: _listener(11),
      systemProxy: _proxy(),
    );
    expect(observed.available, isFalse);
    expect(observed.helpers, ['easyAI']);
    expect(observed.conflicts, ['Clash Verge']);
    expect(parseMacProxyObservation(processes: '').available, isFalse);
  });
}
