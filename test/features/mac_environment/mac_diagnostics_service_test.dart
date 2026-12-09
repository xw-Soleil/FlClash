import 'dart:async';
import 'dart:io';

import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_diagnostics_service.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/models/common.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _DnsAdapter extends MemoryMac {
  List<DnsProbeResult> answers = const [
    DnsProbeResult('', ['192.0.2.1']),
    DnsProbeResult('::1', ['192.0.2.1']),
  ];
  List<String>? servers;
  @override
  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  }) async {
    this.servers = servers;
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
        'languages': ['en-GB'],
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
    List<String>? dns = const ['::1'],
  }) => service.run(
    proxyRunning: running,
    mixedPort: port,
    tunEnabled: tun,
    systemProxyEnabled: systemProxy,
    adapter: adapter,
    snapshot: hasSnapshot ? snapshot : null,
    activeExitProfile: activeExitProfile,
    currentDns: dns,
    readConnections: read ?? () async => [],
  );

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
      expect(adapter.servers, ['::1']);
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
        dns: null,
        read: () => fail('offline'),
      );
      expect(report.checks.map((item) => item.status), [
        DiagnosticStatus.skipped,
        DiagnosticStatus.skipped,
        DiagnosticStatus.ok,
        DiagnosticStatus.ok,
        DiagnosticStatus.skipped,
      ]);
      expect(report.findings, ['No issues in completed checks']);
      expect(adapter.servers, isEmpty);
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
      expect(adapter.servers, ['::1']);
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
