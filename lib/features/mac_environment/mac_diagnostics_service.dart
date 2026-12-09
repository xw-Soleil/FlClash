import 'dart:async';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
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

  Future<MacDiagnosticReport> run({
    required bool proxyRunning,
    required int? mixedPort,
    required bool tunEnabled,
    required bool systemProxyEnabled,
    required MacSettingsAdapter adapter,
    EnvironmentSnapshot? snapshot,
    EnvironmentProfile? activeExitProfile,
    Future<EnvironmentSnapshot> Function()? readSnapshot,
    required List<String>? currentDns,
    required Future<List<TrackerInfo>> Function() readConnections,
  }) async {
    final startedAt = DateTime.now();
    final timer = Stopwatch()..start();
    final observation = observer.observe(
      proxyRunning: proxyRunning,
      mixedPort: mixedPort,
      readConnections: readConnections,
    );
    var conflicts = <String>[];
    final checks = await Future.wait([
      _check(DiagnosticCheckId.corePorts, () async {
        final detail =
            'mixedPort=$mixedPort; TUN=$tunEnabled; systemProxy=$systemProxyEnabled';
        if (!proxyRunning) {
          return (DiagnosticStatus.skipped, 'Core stopped', detail);
        }
        if (mixedPort == null || mixedPort < 1 || mixedPort > 65535) {
          return (DiagnosticStatus.error, 'Invalid mixed port', detail);
        }
        await _checkPort(mixedPort, timeout);
        return !tunEnabled && !systemProxyEnabled
            ? (
                DiagnosticStatus.warning,
                'Neither system proxy nor TUN is enabled',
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
        if (!routes.sampled || result.hasIpDrift || routes.unknownCount > 0) {
          return (
            DiagnosticStatus.warning,
            'AI path changed or unverified',
            detail,
          );
        }
        return (DiagnosticStatus.ok, 'AI paths verified', detail);
      }),
      _check(DiagnosticCheckId.dns, () async {
        final results = await adapter.testDnsResolution(currentDns ?? const []);
        final system = results
            .where((probe) => probe.server.isEmpty)
            .firstOrNull;
        final detail = results
            .map(
              (probe) =>
                  '${probe.server.isEmpty ? 'system' : probe.server}: ${probe.error ?? probe.answers.join(', ')}',
            )
            .join('; ');
        if (system == null ||
            results.any(
              (probe) => probe.error != null || probe.answers.isEmpty,
            )) {
          return (DiagnosticStatus.error, 'DNS lookup failed', detail);
        }
        if (results.any(
          (probe) => !probe.answers.any(system.answers.contains),
        )) {
          return (
            DiagnosticStatus.warning,
            'System and configured DNS answers differ',
            detail,
          );
        }
        return (DiagnosticStatus.ok, 'DNS resolved', detail);
      }),
      _check(DiagnosticCheckId.conflicts, () async {
        conflicts = await adapter.detectConflictProxyApps();
        return conflicts.isEmpty
            ? (DiagnosticStatus.ok, 'No competing proxy detected', null)
            : (
                DiagnosticStatus.warning,
                'Competing proxy software detected',
                conflicts.join(', '),
              );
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
      conflictProcesses: List.unmodifiable(conflicts),
      findings: List.unmodifiable(findings),
      scrubbedText: scrubDiagnosticText(text),
    );
  }
}
