import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/common.dart';

String scrubDiagnosticText(String raw) => raw
    .replaceAll(RegExp(r'(/Users/)[^/\s"<>]+'), '/Users/[redacted]')
    .replaceAllMapped(
      RegExp(r'\b(Bearer\s+)[^\s,"\x27;]+', caseSensitive: false),
      (match) => '${match[1]}[redacted]',
    )
    .replaceAllMapped(
      RegExp(
        r'''((?:[\w.-]*[-_.])?(?:api[-_ ]?key|password|passwd|secret|token)["']?\s*[:=]\s*)(?:\[redacted\]|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|[^\s,;&}\]]+)''',
        caseSensitive: false,
      ),
      (match) => '${match[1]}[redacted]',
    );

Future<MacDnsPath> observeMacDnsPath(
  MacSettingsAdapter adapter, {
  Future<CoreNetworkSnapshot?> Function()? readCore,
}) async {
  Future<T?> attempt<T>(Future<T> Function() read) async {
    try {
      return await read().timeout(const Duration(seconds: 3));
    } catch (_) {
      return null;
    }
  }

  final (core, path) = await (
    readCore == null ? Future<CoreNetworkSnapshot?>.value() : attempt(readCore),
    attempt(adapter.readDnsPath),
  ).wait;
  return MacDnsPath(
    core: core,
    routes: path?.routes ?? const {},
    plan: path?.plan,
  );
}

String? _upstreamOf(String raw) {
  if (raw.isEmpty || raw.contains(',')) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.hasPort && (uri.port < 1 || uri.port > 65535)) {
    return null;
  }
  final scheme = uri.scheme;
  if (!const {'udp', 'tcp', 'tls', 'https', 'quic', 'h3'}.contains(scheme)) {
    return null;
  }
  final ip = InternetAddress.tryParse(uri.host);
  if (ip == null) {
    return RegExp(r'^[a-z0-9-]+(?:\.[a-z0-9-]+)+\.?$').hasMatch(uri.host)
        ? scheme.toUpperCase()
        : null;
  }
  return Uri(
    scheme: scheme,
    host: ip.address,
    port: uri.hasPort ? uri.port : null,
  ).toString();
}

bool _during(DnsQuery query, DateTime started, DateTime ended) =>
    !query.time.isBefore(started) &&
    !query.time.isAfter(ended) &&
    query.delay >= 0 &&
    query.delay <= ended.difference(query.time).inMilliseconds;

String _domain(DnsQuery query) =>
    query.domain.toLowerCase().replaceFirst(RegExp(r'\.$'), '');

Set<String> _addresses(List<String> answers, InternetAddressType family) => {
  for (final answer in answers)
    if (InternetAddress.tryParse(answer) case final ip? when ip.type == family)
      ip.address,
};

bool _inBenchmarkRange(String ip) =>
    ip.startsWith('198.18.') || ip.startsWith('198.19.');

String? _soaData(List<String> answers) {
  if (answers.length != 1) return null;
  final raw = answers.single.trim().toLowerCase().replaceAll(
    RegExp(r'\s+'),
    ' ',
  );
  return RegExp(r'^\S+\. \S+\.(?: [0-9]+){5}$').hasMatch(raw) ? raw : null;
}

String _queryLabel(DnsQuery? query) {
  final strings = currentAppLocalizations;
  if (query == null) return strings.macEnvDnsNoRecord;
  if (query.isFailed) return strings.error;
  if (query.cached) return strings.cache;
  return _upstreamOf(query.upstream) ?? strings.unknown;
}

({bool observed, String label}) _probeEvidence(
  Iterable<DnsQuery> queries, {
  required String type,
  required DateTime started,
  required DateTime ended,
  required bool Function(List<String>) matches,
}) {
  final records = queries.where(
    (q) =>
        q.type == type &&
        q.initiator == DnsQueryInitiator.app &&
        _domain(q) == macDnsProbeHost &&
        _during(q, started, ended),
  );
  final query = records.firstOrNull;
  if (query == null || query.isFailed || query.cached) {
    return (observed: false, label: _queryLabel(query));
  }
  if (records.any(
    (q) =>
        q.upstream != query.upstream ||
        q.cached ||
        q.isFailed ||
        !matches(q.answers),
  )) {
    return (observed: false, label: currentAppLocalizations.unknown);
  }
  final upstream = _upstreamOf(query.upstream);
  return (
    observed: upstream != null,
    label: upstream ?? currentAppLocalizations.unknown,
  );
}

typedef _Finding = (DiagnosticStatus, String, String?);

class MacDiagnosticsService {
  MacDiagnosticsService({
    required this.observer,
    this.timeout = const Duration(seconds: 10),
    Future<void> Function(int, Duration) checkPort = _connect,
  }) : _checkPort = checkPort;
  final AiExitObserver observer;
  final Duration timeout;
  final Future<void> Function(int, Duration) _checkPort;

  static Future<void> _connect(int port, Duration timeout) async =>
      (await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: timeout,
      )).destroy();

  Future<DiagnosticCheckItem> _check(
    DiagnosticCheckId id,
    Future<_Finding> Function() action,
  ) async {
    final timer = Stopwatch()..start();
    final _Finding finding;
    try {
      finding = await action().timeout(timeout);
    } catch (error) {
      return DiagnosticCheckItem(
        id: id,
        status: DiagnosticStatus.error,
        summary: '${id.name}: check failed',
        detail: scrubDiagnosticText(error.toString()),
        durationMs: timer.elapsedMilliseconds,
      );
    }
    return DiagnosticCheckItem(
      id: id,
      status: finding.$1,
      summary: finding.$2,
      detail: finding.$3 == null ? null : scrubDiagnosticText(finding.$3!),
      durationMs: timer.elapsedMilliseconds,
    );
  }

  Future<_Finding> _dnsCheck({
    required MacSettingsAdapter adapter,
    required MacDnsPath path,
    required bool running,
    required DateTime started,
    required Future<AiExitObservation> observation,
    required List<DnsQuery> Function() readQueries,
  }) async {
    final strings = currentAppLocalizations;
    const host = macDnsProbeHost;
    final detail = [
      'macOS · ${path.routes.isEmpty ? strings.macEnvDnsUnverified : path.detail}',
      if (running && path.hasSecondary) strings.macEnvDnsPriority,
      if (path.core case final core?)
        '${strings.core} · ${core.tun ? core.device : strings.disabled} · DNS ${core.resolvers.join(", ")}',
    ];
    if (!running) {
      return (
        DiagnosticStatus.skipped,
        strings.macEnvDnsUnverified,
        detail.join('\n'),
      );
    }
    final lookupStart = DateTime.now();
    final results = await adapter.testDnsResolution(const [], host: host);
    final lookupEnd = DateTime.now();
    final system = results.where((probe) => probe.server.isEmpty).firstOrNull;
    final answers = system?.answers ?? const <String>[];
    detail.add(
      '$host · ${answers.isEmpty ? strings.macEnvDnsFailed : answers.join(", ")}',
    );
    if (system == null || system.error != null || answers.isEmpty) {
      return (
        DiagnosticStatus.error,
        strings.macEnvDnsFailed,
        detail.join('\n'),
      );
    }
    // Fake-IP may answer A locally. SOA is an independent TUN query and
    // must never provide upstream evidence for the earlier system lookup.
    final server = path.probeServer;
    final tunStart = DateTime.now();
    final (
      probe,
      soa,
    ) = server == null || tunStart.difference(started) >= timeout
        ? (null, null)
        : await (
            adapter.probeTunDns(path),
            adapter.probeTunDns(path, soa: true),
          ).wait;
    final tunEnd = DateTime.now();
    if (timeout - tunEnd.difference(started) >
        const Duration(milliseconds: 250)) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    final remaining = timeout * .7 - DateTime.now().difference(started);
    if (remaining > Duration.zero) {
      try {
        await observation.timeout(remaining);
      } catch (_) {
        // AI probe failures are reported by the separate AI path check.
      }
    }
    final now = DateTime.now();
    final queries = readQueries().reversed
        .where((q) => _during(q, started, now))
        .toList();
    final systemV4 = _addresses(answers, InternetAddressType.IPv4);
    final systemV6 = _addresses(answers, InternetAddressType.IPv6);
    final synthetic = systemV4.any(_inBenchmarkRange);
    var linked = !synthetic && (systemV4.isNotEmpty || systemV6.isNotEmpty);
    for (final (type, family, expected) in [
      ('A', InternetAddressType.IPv4, systemV4),
      ('AAAA', InternetAddressType.IPv6, systemV6),
    ]) {
      if (expected.isEmpty) continue;
      final evidence = _probeEvidence(
        queries,
        type: type,
        started: lookupStart,
        ended: lookupEnd,
        matches: (records) =>
            !synthetic &&
            const SetEquality<String>().equals(
              expected,
              _addresses(records, family),
            ),
      );
      linked = linked && evidence.observed;
      detail.add('$host · $type · ${strings.upstream} · ${evidence.label}');
    }
    for (final target in AiTraceTarget.values) {
      final name = target.host;
      final matches = queries.where(
        (q) => (q.type == 'A' || q.type == 'AAAA') && _domain(q) == name,
      );
      final labels = matches.map(_queryLabel).toSet();
      final label = labels.isEmpty
          ? strings.macEnvDnsNoRecord
          : labels.join(', ');
      detail.add('$name · ${strings.upstream} · $label');
    }
    var comparable = server == null;
    var matchesFakeIpRange = false;
    if (server != null) {
      final tunV4 = probe?.answers.toSet() ?? <String>{};
      final valid =
          probe?.server == server &&
          probe?.error == null &&
          tunV4.isNotEmpty &&
          systemV4.isNotEmpty;
      comparable = valid && const SetEquality<String>().equals(systemV4, tunV4);
      matchesFakeIpRange =
          comparable && systemV4.every(_inBenchmarkRange) && systemV6.isEmpty;
      detail.add(
        'TUN · $server · ${tunV4.isEmpty ? strings.unknown : tunV4.join(", ")}',
      );
      detail.add(
        !valid
            ? strings.macEnvDnsProbeFailed
            : comparable
            ? strings.macEnvDnsProbeSame
            : strings.macEnvDnsProbeMismatch,
      );
      final answer = soa?.server == server && soa?.error == null
          ? _soaData(soa!.answers)
          : null;
      final label = answer == null
          ? strings.macEnvDnsProbeFailed
          : _probeEvidence(
              queries,
              type: 'SOA',
              started: tunStart,
              ended: tunEnd,
              matches: (records) => _soaData(records) == answer,
            ).label;
      detail.add('TUN · $host · SOA · ${strings.upstream} · $label');
    }
    detail.add(strings.macEnvBrowserDnsUnknown);
    if (matchesFakeIpRange) {
      return (
        DiagnosticStatus.warning,
        strings.macEnvDnsFakeIp,
        detail.join('\n'),
      );
    }
    return linked && path.verified && comparable
        ? (DiagnosticStatus.ok, strings.macEnvDnsResolved, detail.join('\n'))
        : (
            DiagnosticStatus.warning,
            strings.macEnvDnsPartial,
            detail.join('\n'),
          );
  }

  Future<MacDiagnosticReport> run({
    required bool proxyRunning,
    required int? mixedPort,
    required MacDnsPath dnsPath,
    required bool systemProxyEnabled,
    required MacSettingsAdapter adapter,
    EnvironmentSnapshot? snapshot,
    EnvironmentProfile? activeExitProfile,
    BrowserCheck? browserCheck,
    Future<EnvironmentSnapshot> Function()? readSnapshot,
    required List<DnsQuery> Function() readQueries,
    required Future<List<TrackerInfo>> Function() readConnections,
  }) async {
    final startedAt = DateTime.now();
    final timer = Stopwatch()..start();
    final observation = observer.observe(
      proxyRunning: proxyRunning,
      mixedPort: mixedPort,
      readConnections: readConnections,
    );
    var proxies = const MacProxyObservation(available: false);
    final checks = await Future.wait([
      _check(DiagnosticCheckId.corePorts, () async {
        final core = dnsPath.core;
        final detail =
            'mixedPort=$mixedPort; TUN=${core?.tun ?? "?"}; Core IPv6 off=${core?.ipv6Off ?? "?"}; systemProxySetting=$systemProxyEnabled';
        if (!proxyRunning) {
          return (DiagnosticStatus.skipped, 'Core stopped', detail);
        }
        if (mixedPort == null || mixedPort < 1 || mixedPort > 65535) {
          return (DiagnosticStatus.error, 'Invalid mixed port', detail);
        }
        await _checkPort(mixedPort, timeout);
        return core == null || !core.tun && !systemProxyEnabled
            ? (
                DiagnosticStatus.warning,
                core == null
                    ? currentAppLocalizations.macEnvDnsUnverified
                    : 'Neither system proxy nor TUN is enabled',
                detail,
              )
            : (DiagnosticStatus.ok, 'Local proxy reachable', detail);
      }),
      _check(DiagnosticCheckId.aiPaths, () async {
        final result = await observation;
        final routes = result.routeSample;
        final detail = [
          for (final trace in result.traces.values)
            '${trace.target.label}: ${trace.stage.name} HTTP ${trace.httpStatus ?? '-'} (${trace.latencyMs} ms)',
          'DIRECT=${routes.directCount}',
          if (routes.error != null) routes.error!,
        ].join('; ');
        if (!proxyRunning) {
          return (DiagnosticStatus.skipped, 'AI probes inactive', detail);
        }
        if (result.hasDirectLeak) {
          return (
            DiagnosticStatus.error,
            'Direct AI connections detected',
            detail,
          );
        }
        if (result.traces.values.any((trace) => !trace.ok)) {
          return (DiagnosticStatus.error, 'AI trace failed', detail);
        }
        if (!routes.sampled ||
            result.hasIpDrift ||
            routes.unknownCount > 0 ||
            routes.rejectedCount > 0 ||
            routes.proxyCount == 0) {
          return (
            DiagnosticStatus.warning,
            'AI path changed or unverified',
            detail,
          );
        }
        return (DiagnosticStatus.ok, 'AI paths verified', detail);
      }),
      _check(
        DiagnosticCheckId.dns,
        () => _dnsCheck(
          path: dnsPath,
          adapter: adapter,
          running: proxyRunning,
          started: startedAt,
          observation: observation,
          readQueries: readQueries,
        ),
      ),
      _check(DiagnosticCheckId.conflicts, () async {
        final strings = currentAppLocalizations;
        proxies = await adapter.observeProxies().timeout(timeout);
        final status =
            proxies.confirmed.isNotEmpty && proxyRunning && systemProxyEnabled
            ? DiagnosticStatus.error
            : proxies.conflicts.isNotEmpty || !proxies.available
            ? DiagnosticStatus.warning
            : DiagnosticStatus.ok;
        return (status, proxies.summary(strings), proxies.detail(strings));
      }),
      _check(DiagnosticCheckId.systemEnv, () async {
        final current = readSnapshot == null ? snapshot : await readSnapshot();
        if (current == null) {
          return (
            DiagnosticStatus.skipped,
            'Environment snapshot unavailable',
            null,
          );
        }
        final mismatches = [...current.errors.keys];
        final target = current.targetRegion;
        final country = current.targetCountryCode;
        if (country != null) {
          final result = await observation;
          for (final trace in result.traces.values) {
            if (trace.ok &&
                current.exitCheck(trace.countryCode).matches != true) {
              mismatches.add(
                '${trace.target.label}: ${trace.countryCode ?? '-'} ≠ $country',
              );
            }
          }
        }
        if (current.timezoneCheck(activeExitProfile?.timezone).matches ==
            false) {
          mismatches.add(
            'exitTimezone: ${current.currentTimezone} ≠ ${activeExitProfile!.timezone}',
          );
        }
        final language = activeExitProfile?.language ?? current.targetLanguage;
        final zone = activeExitProfile?.timezone ?? current.targetTimezone;
        final policy = current.values['chromePolicy'] as List?;
        if (language != null &&
            current.chromeManaged &&
            policy?.firstOrNull != language) {
          mismatches.add('ForcedLanguages');
        }
        if (browserCheck != null &&
            language != null &&
            zone != null &&
            !browserCheck.matches(language, zone)) {
          mismatches.add(currentAppLocalizations.macEnvMismatch);
        }
        if (activeExitProfile != null) {
          if (current.currentLanguage != language) mismatches.add('languages');
          if (current.values['locale'] != activeExitProfile.locale) {
            mismatches.add('locale');
          }
        }
        final expected = {
          if (current.targetTimezone != null)
            'timezone': current.targetTimezone,
          if (target != null) ...{
            'autoTimezone': false,
            'languages': [target.language],
            'locale': target.locale,
          },
          ...current.journal.target,
        };
        for (final entry in expected.entries) {
          if (entry.key != 'networkTime' &&
              !const DeepCollectionEquality().equals(
                current.values[entry.key],
                entry.value,
              )) {
            mismatches.add(entry.key);
          }
        }
        final detail = [
          'region=${target?.code ?? country ?? '-'}',
          'timezone=${current.values['timezone']}',
          'autoTimezone=${current.values['autoTimezone']}',
          'languages=${current.values['languages']}',
          'locale=${current.values['locale']}',
          'pending=${current.journal.original.length}',
          if (current.chromeManaged) 'ForcedLanguages=${policy?.join(", ")}',
          if (browserCheck == null)
            currentAppLocalizations.macEnvBrowserUnverified
          else ...[
            'Accept-Language=${browserCheck.acceptLanguage}',
            'navigator.languages=${browserCheck.languages.join(", ")}',
            'Intl.timeZone=${browserCheck.timezone}',
          ],
          ...mismatches.toSet(),
        ].join('; ');
        return mismatches.isEmpty
            ? (DiagnosticStatus.ok, 'Environment consistent', detail)
            : (
                DiagnosticStatus.warning,
                'Environment mismatch or unreadable setting',
                detail,
              );
      }),
    ]);
    final findings = [
      for (final check in checks)
        if (check.status == DiagnosticStatus.warning ||
            check.status == DiagnosticStatus.error)
          check.summary,
    ];
    if (findings.isEmpty) {
      findings.add(
        checks.any((check) => check.status == DiagnosticStatus.skipped)
            ? 'No issues in completed checks'
            : 'No issues found',
      );
    }
    final duration = timer.elapsedMilliseconds;
    final text = [
      '${startedAt.toIso8601String()} ($duration ms)',
      for (final check in checks)
        '${check.id.name} [${check.status.name}] ${check.summary} (${check.durationMs} ms)${check.detail == null ? '' : ': ${check.detail}'}',
      ...findings,
    ].join('\n');
    return MacDiagnosticReport(
      startedAt: startedAt,
      durationMs: duration,
      checks: List.unmodifiable(checks),
      proxies: proxies,
      findings: List.unmodifiable(findings),
      scrubbedText: scrubDiagnosticText(text),
    );
  }
}
