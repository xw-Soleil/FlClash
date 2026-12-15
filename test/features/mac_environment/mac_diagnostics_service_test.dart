import 'dart:async';
import 'dart:io';

import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_diagnostics_service.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/models/common.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

const _soa = 'ns.example.net. admin.example.net. 1 3600 1800 604800 3600';

class _DnsAdapter extends MemoryMac {
  List<DnsProbeResult> answers = const [
    DnsProbeResult('', ['192.0.2.1']),
    DnsProbeResult('::1', ['192.0.2.1']),
  ];
  List<String>? servers;
  DnsProbeResult? tunAnswer = const DnsProbeResult('198.18.0.2', ['192.0.2.1']);
  DnsProbeResult? soaAnswer = const DnsProbeResult('198.18.0.2', [_soa]);
  late DateTime lookupTime;
  DateTime? soaTime;
  var compared = false;

  @override
  Future<DnsProbeResult?> probeTunDns(
    MacDnsPath path, {
    bool soa = false,
  }) async {
    if (soa) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      soaTime = DateTime.now();
      return soaAnswer;
    }
    compared = true;
    return tunAnswer;
  }

  @override
  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  }) async {
    this.servers = servers;
    lookupTime = DateTime.now();
    return answers;
  }
}

void main() {
  late _DnsAdapter adapter;
  late AiExitObserver observer;
  late MacDiagnosticsService service;
  late EnvironmentSnapshot snapshot;
  late TraceResponse trace;
  setUp(() {
    adapter = _DnsAdapter();
    trace = (status: 200, body: 'ip=192.0.2.1\nloc=GB');
    observer = AiExitObserver(request: (_, _, _) async => trace);
    service = MacDiagnosticsService(
      observer: observer,
      checkPort: (_, _) async {},
    );
    snapshot = EnvironmentSnapshot(
      EnvironmentJournal(region: 'UK', original: {'locale': 'en_US'}),
      {
        'timezone': 'Europe/London',
        'autoTimezone': false,
        'languages': ['en-US'],
        'locale': 'en_GB',
      },
      {},
    );
  });

  Future<MacDiagnosticReport> run({
    bool running = true,
    int? port = 12345,
    bool tun = true,
    bool systemProxy = false,
    bool hasSnapshot = true,
    EnvironmentProfile? activeExitProfile,
    Future<List<TrackerInfo>> Function()? read,
    List<DnsQuery> Function()? readQueries,
    BrowserCheck? browserCheck,
  }) => service.run(
    proxyRunning: running,
    mixedPort: port,
    dnsPath: MacDnsPath(
      core: running
          ? (
              tun: tun,
              ipv6Off: true,
              device: 'utun34',
              resolvers: ['198.18.0.2'],
            )
          : null,
      routes: const {'198.18.0.2': 'utun34'},
    ),
    systemProxyEnabled: systemProxy,
    adapter: adapter,
    snapshot: hasSnapshot ? snapshot : null,
    browserCheck: browserCheck,
    activeExitProfile: activeExitProfile,
    readQueries:
        readQueries ??
        () => [
          DnsQuery(
            domain: 'example.com',
            initiator: DnsQueryInitiator.app,
            type: 'A',
            time: adapter.lookupTime,
            answers: const ['192.0.2.1'],
            upstream: 'https://secret@1.1.1.1/dns-query?key=private#proxy',
          ),
        ],
    readConnections:
        read ??
        () async => [
          TrackerInfo(
            id: '1',
            start: DateTime.utc(2026),
            metadata: const Metadata(host: 'openai.com'),
            chains: ['proxy'],
            rule: 'Match',
            rulePayload: '',
          ),
        ],
  );

  test(
    'the TUN probe cannot supply evidence for the system upstream',
    () async {
      final unlinked = await run(
        readQueries: () => [
          DnsQuery(
            domain: 'example.com',
            type: 'A',
            initiator: DnsQueryInitiator.app,
            time: adapter.soaTime!,
            answers: const ['192.0.2.1'],
            upstream: 'https://192.0.2.8/dns-query',
          ),
        ],
      );
      expect(adapter.compared, isTrue);
      expect(unlinked.checks[2].status, DiagnosticStatus.warning);
      expect(unlinked.checks[2].detail, contains('same IPv4 addresses'));
      expect((await run()).checks[2].status, DiagnosticStatus.ok);
      adapter.tunAnswer = const DnsProbeResult('198.18.0.2', ['192.0.2.2']);
      final drift = (await run()).checks[2];
      expect(drift.status, DiagnosticStatus.warning);
      expect(drift.detail, contains('IPv4 answers differ'));
      adapter.tunAnswer = const DnsProbeResult(
        '198.18.0.2',
        [],
        error: 'failed',
      );
      final failed = (await run()).checks[2];
      expect(failed.status, DiagnosticStatus.warning);
      expect(failed.detail, contains('Could not compare'));
      adapter.tunAnswer = null;
      expect((await run()).checks[2].status, DiagnosticStatus.warning);
      adapter.compared = false;
      adapter.soaTime = null;
      await run(tun: false);
      expect(adapter.compared, isFalse);
      expect(adapter.soaTime, isNull);
    },
  );

  test(
    'distinguishes helpers, incomplete scans and conflicting listeners',
    () async {
      adapter.proxies = const MacProxyObservation(helpers: ['easyAI']);
      final clean = await run();
      expect(clean.conflictProcesses, isEmpty);
      expect(clean.checks[3].status, DiagnosticStatus.ok);
      expect(clean.checks[3].detail, contains('Background helpers · easyAI'));
      adapter.proxies = const MacProxyObservation(available: false);
      expect((await run()).checks[3].status, DiagnosticStatus.warning);
      adapter.proxies = const MacProxyObservation(
        possible: ['Surge'],
        confirmed: ['Clash Verge'],
        helpers: ['easyAI'],
      );
      expect((await run()).checks[3].status, DiagnosticStatus.warning);
      final occupied = await run(systemProxy: true);
      expect(occupied.checks[3].status, DiagnosticStatus.error);
      expect(occupied.conflictProcesses, ['Clash Verge', 'Surge']);
      expect(occupied.checks[3].summary, 'System proxy points to Clash Verge');
      expect(occupied.checks[3].detail, contains('Surge'));
      expect(occupied.checks[3].detail, contains('easyAI'));
    },
  );

  test(
    'matching Fake-IP answers explain local replies without proving upstream DNS',
    () async {
      adapter.answers = const [
        DnsProbeResult('', ['198.18.0.54']),
      ];
      adapter.tunAnswer = const DnsProbeResult('198.18.0.2', ['198.18.0.54']);
      final item = (await run(readQueries: () => const [])).checks[2];
      expect(item.status, DiagnosticStatus.warning);
      expect(item.summary, contains('Fake-IP'));
      expect(item.detail, contains('No query observed'));
      adapter.tunAnswer = const DnsProbeResult('198.18.0.2', ['198.18.0.55']);
      final mismatch = (await run(readQueries: () => const [])).checks[2];
      expect(mismatch.summary, isNot(contains('Fake-IP')));
      expect(mismatch.detail, contains('IPv4 answers differ'));
    },
  );

  test(
    'a separate TUN SOA probe can observe an upstream but cannot prove Fake-IP resolution',
    () async {
      adapter.answers = const [
        DnsProbeResult('', ['198.18.0.54']),
      ];
      adapter.tunAnswer = const DnsProbeResult('198.18.0.2', ['198.18.0.54']);
      final item = (await run(
        readQueries: () => [
          DnsQuery(
            domain: 'example.com',
            type: 'A',
            time: adapter.lookupTime,
            initiator: DnsQueryInitiator.app,
            answers: const ['198.18.0.54'],
            upstream: 'tls://192.0.2.8:853',
          ),
          DnsQuery(
            domain: 'Example.com.',
            type: 'SOA',
            time: adapter.soaTime!,
            initiator: DnsQueryInitiator.app,
            answers: [_soa.toUpperCase().replaceAll(' ', '\t')],
            upstream: 'https://secret@192.0.2.7/dns-query?key=private',
          ),
        ],
      )).checks[2];
      expect(item.status, DiagnosticStatus.warning);
      expect(item.summary, contains('Fake-IP'));
      expect(item.detail, contains('TUN · example.com · SOA'));
      expect(item.detail, contains('https://192.0.2.7'));
      for (final sensitive in [
        '192.0.2.8',
        'secret',
        'private',
        'example.net',
      ]) {
        expect(item.detail, isNot(contains(sensitive)));
      }
    },
  );

  test(
    'TUN SOA evidence must be fresh, unique and match the TUN response',
    () async {
      service = MacDiagnosticsService(
        observer: observer,
        timeout: const Duration(milliseconds: 200),
        checkPort: (_, _) async {},
      );
      DnsQuery soa() => DnsQuery(
        domain: 'example.com',
        type: 'SOA',
        time: adapter.soaTime!,
        initiator: DnsQueryInitiator.app,
        answers: const [_soa],
        upstream: 'https://192.0.2.7/dns-query',
      );
      for (final read in <List<DnsQuery> Function()>[
        () => [soa().copyWith(time: adapter.lookupTime)],
        () => [soa().copyWith(delay: 30000)],
        () => [soa().copyWith(initiator: DnsQueryInitiator.rule)],
        () => [soa().copyWith(rcode: 'SERVFAIL')],
        () => [soa().copyWith(cached: true)],
        () => [
          soa().copyWith(answers: [_soa.replaceFirst('1', '2')]),
        ],
        () => [soa(), soa().copyWith(upstream: 'tls://192.0.2.9')],
        () => [soa().copyWith(answers: const []), soa()],
      ]) {
        final detail = (await run(readQueries: read)).checks[2].detail;
        expect(detail, isNot(contains('192.0.2.7')));
        expect(detail, isNot(contains('192.0.2.9')));
      }
      adapter.soaAnswer = const DnsProbeResult('198.18.0.3', [_soa]);
      final detail = (await run(readQueries: () => [soa()])).checks[2].detail;
      expect(detail, isNot(contains('192.0.2.7')));
    },
  );

  test('every system address needs a corresponding upstream record', () async {
    adapter.answers = const [
      DnsProbeResult('', ['192.0.2.1', '192.0.2.2', '2001:db8::1']),
    ];
    adapter.tunAnswer = const DnsProbeResult('198.18.0.2', [
      '192.0.2.2',
      '192.0.2.1',
    ]);
    DnsQuery a() => DnsQuery(
      domain: 'example.com',
      type: 'A',
      time: adapter.lookupTime,
      initiator: DnsQueryInitiator.app,
      answers: const ['192.0.2.1', '192.0.2.2'],
      upstream: 'udp://192.0.2.53:53',
    );
    DnsQuery aaaa() =>
        a().copyWith(type: 'AAAA', answers: const ['2001:db8::1']);
    final valid = await run(readQueries: () => [a(), aaaa()]);
    expect(valid.checks[2].status, DiagnosticStatus.ok);
    for (final read in <List<DnsQuery> Function()>[
      () => [a()],
      () => [
        a().copyWith(answers: const ['192.0.2.1']),
        aaaa(),
      ],
      () => [a().copyWith(upstream: 'system'), aaaa()],
      () => [a().copyWith(upstream: '192.0.2.53:853'), aaaa()],
      () => [
        a().copyWith(upstream: 'udp://192.0.2.53,udp://192.0.2.54'),
        aaaa(),
      ],
      () => [a().copyWith(upstream: 'https:///dns-query'), aaaa()],
    ]) {
      final item = (await run(readQueries: read)).checks[2];
      expect(item.status, DiagnosticStatus.warning);
    }
  });

  test(
    'includes late AI evidence without letting a cached AAAA hide a fresh A',
    () async {
      var probed = false;
      service = MacDiagnosticsService(
        observer: AiExitObserver(
          request: (_, _, _) async {
            await Future<void>.delayed(const Duration(milliseconds: 280));
            probed = true;
            return trace;
          },
        ),
        checkPort: (_, _) async {},
      );
      final item = (await run(
        readQueries: () => [
          DnsQuery(
            domain: 'Example.com.',
            type: 'A',
            time: adapter.lookupTime,
            initiator: DnsQueryInitiator.app,
            answers: const ['192.0.2.1'],
            upstream: 'tls://192.0.2.8:853',
          ),
          DnsQuery(
            domain: 'example.com',
            type: 'AAAA',
            time: adapter.lookupTime,
            initiator: DnsQueryInitiator.app,
            cached: true,
          ),
          DnsQuery(
            domain: 'claude.ai',
            type: 'A',
            time: DateTime.utc(2020),
            upstream: 'https://192.0.2.5/dns-query',
          ),
          if (probed) ...[
            DnsQuery(
              domain: 'claude.ai',
              type: 'A',
              time: adapter.soaTime!,
              upstream: 'https://secret@192.0.2.7/dns-query',
            ),
            DnsQuery(
              domain: 'claude.ai',
              type: 'AAAA',
              time: adapter.soaTime!,
              upstream: 'tls://192.0.2.6',
            ),
          ],
        ],
      )).checks[2];
      expect(item.status, DiagnosticStatus.ok);
      expect(item.detail, contains('192.0.2.8'));
      expect(item.detail, contains('192.0.2.7'));
      expect(item.detail, contains('192.0.2.6'));
      expect(item.detail, isNot(contains('192.0.2.5')));
      expect(item.detail, isNot(contains('secret')));
    },
  );

  test('cached, stale or unrelated answers never verify an upstream', () async {
    for (final (cached, stale, ip) in [
      (true, false, '192.0.2.1'),
      (false, true, '192.0.2.1'),
      (false, false, '192.0.2.2'),
    ]) {
      final result = await run(
        readQueries: () => [
          DnsQuery(
            domain: 'example.com',
            type: 'A',
            time: stale ? DateTime.utc(2020) : adapter.lookupTime,
            initiator: DnsQueryInitiator.app,
            cached: cached,
            answers: [ip],
            upstream: 'https://secret@1.1.1.1/dns-query',
          ),
        ],
      );
      final dns = result.checks[2];
      expect(dns.status, DiagnosticStatus.warning);
      expect(dns.detail, isNot(contains('secret')));
      if (cached) expect(dns.detail, contains('Cache'));
    }
    final noData = await run(readQueries: () => const []);
    expect(noData.checks[2].status, DiagnosticStatus.warning);
    expect(
      noData.checks[2].detail,
      contains('Browser secure DNS was not tested'),
    );
  });

  test(
    'a system language policy and the browser evidence appear separately',
    () async {
      snapshot = EnvironmentSnapshot(snapshot.journal, {
        ...snapshot.values,
        'chromeManaged': true,
        'chromePolicy': ['en-GB', 'en'],
      }, {});
      final check = (await run(
        browserCheck: const BrowserCheck(
          acceptLanguage: 'en-US',
          languages: ['en-US', 'en'],
          timezone: 'Europe/London',
          chrome: true,
        ),
      )).checks.last;
      expect(check.status, DiagnosticStatus.warning);
      expect(check.detail, contains('ForcedLanguages=en-GB, en'));
      expect(check.detail, contains('Accept-Language=en-US'));
      expect(check.detail, contains('navigator.languages=en-US, en'));
    },
  );

  test(
    'Dubai time, UAE formatting and English browser evidence agree',
    () async {
      trace = (status: 200, body: 'ip=192.0.2.1\nloc=AE');
      snapshot = EnvironmentSnapshot(
        EnvironmentJournal(region: 'AE', countryCode: 'AE'),
        {
          'timezone': 'Asia/Dubai',
          'autoTimezone': false,
          'languages': ['en-US'],
          'locale': 'en_AE',
          'chromePolicy': ['en-US', 'en'],
        },
        {},
      );
      final report = await run(
        activeExitProfile: EnvironmentProfile.fromExitGeo(
          ip: '192.0.2.1',
          countryCode: 'AE',
        ),
        browserCheck: const BrowserCheck(
          acceptLanguage: 'en-US',
          languages: ['en-US', 'en'],
          timezone: 'Asia/Dubai',
          chrome: true,
        ),
      );
      expect(report.checks.last.status, DiagnosticStatus.ok);
    },
  );

  test('an unreadable Core leaves the route evidence unknown', () async {
    final path = await observeMacDnsPath(
      adapter,
      readCore: () => throw StateError('no core'),
    );
    expect(path.verified, isFalse);
    expect(path.core, isNull);
  });

  test(
    'exit timezone drift is visible before any preset and when country has no preset',
    () async {
      final profile = EnvironmentProfile.fromExitGeo(
        ip: '192.0.2.9',
        countryCode: 'CA',
        timezone: 'America/Vancouver',
      );
      snapshot = EnvironmentSnapshot(EnvironmentJournal(), {
        'timezone': 'America/Toronto',
      }, {});
      final check = (await run(activeExitProfile: profile)).checks.last;
      expect(check.status, DiagnosticStatus.warning);
      expect(
        check.detail,
        contains('exitTimezone: America/Toronto ≠ America/Vancouver'),
      );
      snapshot = EnvironmentSnapshot(
        EnvironmentJournal(
          countryCode: 'CA',
          target: {'timezone': 'America/Vancouver'},
        ),
        {'timezone': 'America/Vancouver'},
        {},
      );
      final matched = (await run(activeExitProfile: profile)).checks.last;
      expect(matched.detail, contains('GB ≠ CA'));
      expect(matched.detail, isNot(contains('exitTimezone')));
    },
  );

  test(
    'all five dimensions run and produce a clean report with timing and status',
    () async {
      final listener = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(listener.close);
      listener.listen((socket) => socket.destroy());
      service = MacDiagnosticsService(observer: observer);
      final report = await run(port: listener.port);
      expect(report.checks.map((item) => item.id), DiagnosticCheckId.values);
      expect(
        report.checks.map((item) => item.status),
        everyElement(DiagnosticStatus.ok),
      );
      expect(
        report.checks.every((item) => item.durationMs <= report.durationMs),
        true,
      );
      expect(report.startedAt.isAfter(DateTime.now()), false);
      expect(report.findings, ['No issues found']);
      expect(report.scrubbedText, contains('Claude: ok HTTP 200'));
      expect(report.scrubbedText, contains('ChatGPT: ok HTTP 200'));
      expect(report.scrubbedText, contains('pending=1'));
      expect(adapter.servers, isEmpty);
      expect(report.scrubbedText, contains('https://1.1.1.1'));
      expect(report.scrubbedText, isNot(contains('secret')));
      expect(report.scrubbedText, isNot(contains('private')));
    },
  );

  test(
    'warnings and errors all become findings without hiding independent checks',
    () async {
      adapter.conflicts = ['Clash Verge', 'Surge'];
      adapter.answers = const [
        DnsProbeResult('', ['192.0.2.1']),
        DnsProbeResult('::1', ['192.0.2.2']),
      ];
      trace = (status: 200, body: 'ip=192.0.2.1\nloc=JP');
      final report = await run(
        tun: false,
        read: () async => [
          TrackerInfo(
            id: '1',
            start: DateTime.utc(2026),
            metadata: const Metadata(host: 'openai.com'),
            chains: ['DIRECT'],
            rule: 'Match',
            rulePayload: '',
          ),
        ],
      );
      expect(report.checks.map((item) => item.status), [
        DiagnosticStatus.warning,
        DiagnosticStatus.error,
        DiagnosticStatus.warning,
        DiagnosticStatus.warning,
        DiagnosticStatus.warning,
      ]);
      expect(report.conflictProcesses, adapter.conflicts);
      expect(report.findings, hasLength(5));
      expect(report.scrubbedText, contains('DIRECT=1'));
      expect(report.checks.last.detail, contains('JP ≠ GB'));
    },
  );

  test(
    'drift, failed traces, failed DNS and an unreadable environment are distinguishable',
    () async {
      await run();
      trace = (status: 200, body: 'ip=192.0.2.2\nloc=GB');
      expect((await run()).checks[1].status, DiagnosticStatus.warning);
      trace = (status: 403, body: '');
      adapter.answers = const [
        DnsProbeResult('', [], error: 'password=private'),
      ];
      snapshot = EnvironmentSnapshot(snapshot.journal, {}, {
        'locale': 'read error',
      });
      final report = await run(port: 65536);
      expect(report.checks.map((item) => item.status), [
        DiagnosticStatus.error,
        DiagnosticStatus.error,
        DiagnosticStatus.error,
        DiagnosticStatus.ok,
        DiagnosticStatus.warning,
      ]);
      expect(report.scrubbedText, isNot(contains('private')));
      expect(report.checks.last.detail, contains('timezone'));
      final denied = await run();
      expect(denied.checks[1].detail, contains('http HTTP 403'));
    },
  );

  test(
    'offline, absent snapshot and absent DNS are explicitly represented',
    () async {
      final report = await run(
        running: false,
        hasSnapshot: false,
        read: () => fail('offline'),
      );
      expect(report.checks.map((item) => item.status), [
        DiagnosticStatus.skipped,
        DiagnosticStatus.skipped,
        DiagnosticStatus.skipped,
        DiagnosticStatus.ok,
        DiagnosticStatus.skipped,
      ]);
      expect(report.findings, ['No issues in completed checks']);
      expect(adapter.servers, isNull);
      expect(adapter.compared, isFalse);
      expect(adapter.soaTime, isNull);
    },
  );

  test(
    'an unresponsive check does not serialize or cancel sibling checks',
    () async {
      final pending = Completer<void>();
      final entered = Completer<void>();
      service = MacDiagnosticsService(
        observer: observer,
        timeout: const Duration(milliseconds: 50),
        checkPort: (_, _) {
          entered.complete();
          return pending.future;
        },
      );
      final future = run();
      await entered.future;
      expect(adapter.servers, isEmpty);
      final report = await future;
      expect(report.checks.first.status, DiagnosticStatus.error);
      expect(report.checks.first.detail, contains('Timeout'));
      expect(
        report.checks.skip(1).map((item) => item.status),
        everyElement(DiagnosticStatus.ok),
      );
      pending.complete();
    },
  );

  test(
    'scrubber removes secrets from headers, queries, JSON and home paths',
    () {
      const input = '''Authorization: Bearer abc123
password="word with spaces"; CLIENT_SECRET='xyz'&API_KEY=abcd
{"access_token":"hidden", "hostname": "example.com"} /Users/example/Library/file''';
      final text = scrubDiagnosticText(input);
      expect(scrubDiagnosticText(text), text);
      for (final sensitive in [
        'abc123',
        'word with spaces',
        'xyz',
        'abcd',
        'hidden',
        '/example/',
      ]) {
        expect(text, isNot(contains(sensitive)));
      }
      expect(text, contains('Bearer [redacted]'));
      expect(text, contains('/Users/[redacted]/Library/file'));
      expect(text, contains('example.com'));
    },
  );
}
