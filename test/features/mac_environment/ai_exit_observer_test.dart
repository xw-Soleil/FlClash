import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/models/common.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.statusCode, this.body);
  @override
  final int statusCode;
  final String body;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream.value(utf8.encode(body)).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers extends Fake implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      expect((name, value), ('accept', 'text/plain'));
}

class _Request extends Fake implements HttpClientRequest {
  _Request(this.response);
  final HttpClientResponse response;
  @override
  bool followRedirects = true;
  @override
  bool persistentConnection = true;
  @override
  final HttpHeaders headers = _Headers();
  @override
  Future<HttpClientResponse> close() async {
    expect(followRedirects, false);
    expect(persistentConnection, false);
    return response;
  }
}

class _Client extends Fake implements HttpClient {
  _Client(this.response);
  final HttpClientResponse response;
  @override
  String Function(Uri)? findProxy;
  @override
  Duration? connectionTimeout;
  @override
  String? userAgent;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    expect(findProxy!(url), 'PROXY 127.0.0.1:12345');
    expect(url.scheme, 'https');
    expect(
      AiTraceTarget.values.map((target) => target.host),
      contains(url.host),
    );
    expect(url.path, '/cdn-cgi/trace');
    expect(userAgent, 'FlClash-AiGuard/1.0');
    return _Request(response);
  }

  @override
  void close({bool force = false}) => expect(force, true);
}

void main() {
  test('inactive or invalid listener never opens a socket', () async {
    var requests = 0;
    final observer = AiExitObserver(
      request: (_, _, _) async {
        requests++;
        throw StateError('unexpected request');
      },
    );
    for (final (running, port) in [
      (false, 443),
      (true, null),
      (true, 0),
      (true, -1),
      (true, 65536),
    ]) {
      final traces = await observer.probeTargets(
        proxyRunning: running,
        mixedPort: port,
      );
      expect(traces.keys, AiTraceTarget.values);
      expect(
        traces.values.every((trace) => trace.stage == AiTraceStage.inactive),
        true,
      );
    }
    final offline = await observer.observe(
      proxyRunning: false,
      mixedPort: null,
      readConnections: () => fail('core stopped'),
    );
    expect(offline.routeSample.sampled, false);
    expect(requests, 0);
  });

  test(
    'drift is per target; malformed and failed responses do not replace a baseline',
    () async {
      var claude = (
        status: 200,
        body: 'ip=192.0.2.1\r\nloc=US\r\ncolo=LAX\r\n',
      );
      final observer = AiExitObserver(
        request: (target, _, _) async => target == AiTraceTarget.claude
            ? claude
            : (status: 200, body: 'ip=2001:db8::1'),
      );
      Future<AiExitObservation> observe() => observer.observe(
        proxyRunning: true,
        mixedPort: 443,
        readConnections: () async => [],
      );
      final initial = (await observe()).traces[AiTraceTarget.claude]!;
      expect(
        (
          initial.ip,
          initial.countryCode,
          initial.colo,
          initial.ipChange,
          initial.httpStatus,
        ),
        ('192.0.2.1', 'US', 'LAX', ExitIpChange.first, 200),
      );
      expect(initial.latencyMs, isNonNegative);
      for (final body in ['loc=US', 'ip=', 'ip=not an IP']) {
        claude = (status: 200, body: body);
        expect(
          (await observe()).traces[AiTraceTarget.claude]!.stage,
          AiTraceStage.invalidTrace,
        );
      }
      claude = (status: 403, body: 'denied');
      expect((await observe()).traces[AiTraceTarget.claude]!.httpStatus, 403);
      claude = (status: 200, body: 'ip=192.0.2.2');
      final changed = await observe();
      expect(changed.hasIpDrift, true);
      expect(
        changed.traces[AiTraceTarget.chatgpt]!.ipChange,
        ExitIpChange.same,
      );
      observer.resetBaseline();
      expect(
        (await observe()).traces.values.every(
          (trace) => trace.ipChange == ExitIpChange.first,
        ),
        true,
      );
    },
  );

  test(
    'both targets and core sampling start independently; reset invalidates late probes',
    () async {
      final requests = <AiTraceTarget>[];
      final pending = Completer<TraceResponse>();
      final observer = AiExitObserver(
        request: (target, _, _) {
          requests.add(target);
          return pending.future;
        },
      );
      final sample = observer.observe(
        proxyRunning: true,
        mixedPort: 1,
        readConnections: () async => throw StateError('offline'),
      );
      expect(requests, AiTraceTarget.values);
      observer.resetBaseline();
      pending.complete((status: 200, body: 'ip=192.0.2.3'));
      final result = await sample;
      expect(result.routeSample.error, contains('offline'));
      expect(
        result.traces.values.every(
          (trace) => trace.ipChange == ExitIpChange.unknown,
        ),
        true,
      );
      expect(
        (await observer.probeTargets(
          proxyRunning: true,
          mixedPort: 1,
        )).values.first.ipChange,
        ExitIpChange.first,
      );
    },
  );

  test('timeouts and unexpected failures remain target-local', () async {
    final observer = AiExitObserver(
      timeout: const Duration(milliseconds: 15),
      request: (target, _, _) {
        if (target == AiTraceTarget.claude) {
          return Completer<TraceResponse>().future;
        }
        throw StateError('failed');
      },
    );
    final result = await observer.observe(
      proxyRunning: true,
      mixedPort: 12345,
      readConnections: () => Completer<List<TrackerInfo>>().future,
    );
    expect(result.traces[AiTraceTarget.claude]!.stage, AiTraceStage.timeout);
    expect(result.traces[AiTraceTarget.chatgpt]!.stage, AiTraceStage.failed);
    expect(result.routeSample.error, contains('Timeout'));
  });

  test(
    'HTTPS transport fixes the proxy, rejects redirects and caps the body',
    () async {
      for (final (status, body, stage) in [
        (200, 'ip=192.0.2.1', AiTraceStage.ok),
        (302, '', AiTraceStage.http),
        (200, 'x' * 16385, AiTraceStage.http),
      ]) {
        final traces = await HttpOverrides.runZoned(
          () => AiExitObserver().probeTargets(
            proxyRunning: true,
            mixedPort: 12345,
          ),
          createHttpClient: (_) => _Client(_Response(status, body)),
        );
        expect(traces.values.map((trace) => trace.stage), everyElement(stage));
      }
    },
  );

  test(
    'loopback proxy sees CONNECT only; denial and broken TLS never retry direct',
    () async {
      for (final tunnel in [false, true]) {
        final proxy = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final hosts = <String>[];
        proxy.listen((socket) {
          final header = StringBuffer();
          var replied = false;
          socket.listen((bytes) {
            if (replied) return;
            header.write(latin1.decode(bytes));
            if (!header.toString().contains('\r\n\r\n')) return;
            replied = true;
            hosts.add(header.toString().split('\r\n').first);
            socket.write(
              tunnel
                  ? 'HTTP/1.1 200 OK\r\n\r\nnot TLS'
                  : 'HTTP/1.1 407 Denied\r\nContent-Length: 0\r\n\r\n',
            );
            unawaited(socket.flush().then((_) => socket.destroy()));
          }, onError: (_) => socket.destroy());
        });
        try {
          final traces = await HttpOverrides.runWithHttpOverrides(
            () => AiExitObserver().probeTargets(
              proxyRunning: true,
              mixedPort: proxy.port,
            ),
            LoopbackTransport(),
          );
          expect(
            hosts,
            unorderedEquals([
              for (final target in AiTraceTarget.values)
                'CONNECT ${target.host}:443 HTTP/1.1',
            ]),
          );
          expect(
            traces.values.map((trace) => trace.stage),
            everyElement(tunnel ? AiTraceStage.tls : AiTraceStage.proxyConnect),
          );
          if (!tunnel) expect(traces.values.first.httpStatus, 407);
        } finally {
          await proxy.close();
        }
      }
    },
  );

  test(
    'AI samples distinguish app bundles, unknown clients and other app destinations',
    () {
      TrackerInfo hit(
        String host,
        List<String> chains, {
        String path = '',
        String process = '',
      }) => TrackerInfo(
        id: host,
        start: DateTime.utc(2026),
        metadata: Metadata(host: host, process: process, processPath: path),
        chains: chains,
        rule: 'DomainSuffix',
        rulePayload: '',
      );
      const helper =
          '/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper.app/Contents/MacOS/Google Chrome Helper';
      final browser = hit(
        'chatgpt.com',
        ['US 01', 'Proxy', aiGuardGroupName],
        path: helper,
        process: 'Google Chrome Helper',
      );
      final sample = sampleTrackerConnections([
        browser,
        hit('chatgpt.com', ['DIRECT']),
        hit(
          'x.claudeusercontent.com',
          ['REJECT-DROP', 'Block'],
          process: 'Chrome',
          path: '/Applications/Claude.app/Contents/MacOS/Claude',
        ),
        hit('private.test', ['US 02', aiGuardGroupName], process: 'codex'),
        hit('api.openai.com', [], process: 'ChatGPT'),
        hit('telemetry.test', ['DIRECT'], process: 'ChatGPT'),
        hit(
          'random.test',
          ['node'],
          process: 'Google Chrome Helper',
          path: helper,
        ),
        browser.copyWith(closedAt: DateTime.utc(2026)),
      ]);
      expect(sample.total, 5);
      expect(sample.items.map((item) => item.kind), [
        AiRouteKind.proxy,
        AiRouteKind.direct,
        AiRouteKind.rejected,
        AiRouteKind.proxy,
        AiRouteKind.unknown,
      ]);
      expect(sample.items.first.process, 'Google Chrome');
      expect(sample.items.first.iconPath, '/Applications/Google Chrome.app');
      expect(sample.items.first.chain.reversed, [
        aiGuardGroupName,
        'Proxy',
        'US 01',
      ]);
      expect(sample.items[1].process, isEmpty);
      expect(sample.items[1].iconPath, isNull);
      expect(sample.items[2].iconPath, isNull);
      expect(sample.items[3].process, 'Codex');
      expect(sample.otherAppItems.single.host, 'telemetry.test');
      final tenants = sampleTrackerConnections([
        hit('Claude-Code.Mintlify.Site.:443', ['DIRECT'], process: 'Chrome'),
        hit('api.claudemcpcontent.com', ['US 01']),
        hit('other.mintlify.site', ['DIRECT'], process: 'Chrome'),
        hit('a.nel.cloudflare.com', ['US 01', 'Cloud'], process: 'ChatGPT'),
        hit('a.nel.cloudflare.com', [
          'US 01',
          aiGuardGroupName,
        ], process: 'ChatGPT'),
      ]);
      expect(tenants.items.map((item) => item.host), [
        'claude-code.mintlify.site',
        'api.claudemcpcontent.com',
        'a.nel.cloudflare.com',
      ]);
      expect(tenants.directCount, 1);
      expect(tenants.otherAppItems.single.host, 'a.nel.cloudflare.com');
      final cli = sampleTrackerConnections([
        hit(
          'other.test',
          ['DIRECT'],
          process: 'claude.exe',
          path: '/opt/node_modules/@anthropic-ai/claude-code/bin/claude.exe',
        ),
        hit(
          'unrelated.test',
          ['DIRECT'],
          process: 'claude.exe',
          path: '/tmp/claude.exe',
        ),
      ]);
      expect(cli.otherAppItems.single.process, 'Claude Code');
      expect(sample.directCount, 1);
    },
  );

  test(
    'AI suffix matching uses the terminal outbound, never the group name',
    () {
      TrackerInfo tracker(
        String host,
        List<String> chains, {
        String remote = '',
        String rule = 'DomainSuffix',
      }) => TrackerInfo(
        id: 'id',
        start: DateTime.utc(2026),
        metadata: Metadata(
          host: host,
          remoteDestination: remote,
          process: 'browser',
        ),
        chains: chains,
        rule: rule,
        rulePayload: '',
      );
      final result = sampleTrackerConnections([
        for (var index = 0; index < 21; index++)
          tracker('API.Claude.AI.', ['DIRECT', 'group']),
        for (final domain in [
          'anthropic.com',
          'claude.com',
          'auth0.openai.com',
          'oaistatic.com',
          'oaiusercontent.com',
          'gemini.google.com',
          'generativelanguage.googleapis.com',
          'aistudio.google.com',
        ])
          tracker(domain, ['node', 'DIRECT']),
        tracker('unrelated.net', ['reject-drop'], remote: 'ChatGPT.com:443'),
        tracker('openai.com', [], rule: 'REJECT'),
        tracker('openai.com', []),
        tracker('notclaude.ai', ['DIRECT']),
        tracker('claude.ai.example.org', ['DIRECT']),
      ]);
      expect(
        (
          result.proxyCount,
          result.directCount,
          result.rejectedCount,
          result.unknownCount,
          result.total,
        ),
        (8, 21, 2, 1, 32),
      );
      expect(result.hasDirectLeak, true);
      expect(result.directItems, hasLength(20));
      final item = result.directItems.first;
      expect(
        [item.host, item.process, item.rule, ...item.chain],
        ['api.claude.ai', 'browser', 'DomainSuffix', 'DIRECT', 'group'],
      );
    },
  );
}
