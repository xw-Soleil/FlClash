import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/features/connection/tracker_app.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/models/common.dart';

typedef TraceResponse = ({int status, String body});
typedef TraceRequest =
    Future<TraceResponse> Function(AiTraceTarget, int, Duration);

class _TraceFailure implements Exception {
  const _TraceFailure(this.stage, this.error, [this.status]);
  final AiTraceStage stage;
  final Object error;
  final int? status;
}

Future<TraceResponse> _requestTrace(
  AiTraceTarget target,
  int port,
  Duration timeout,
) async {
  final client = HttpClient()
    ..connectionTimeout = timeout
    ..userAgent = 'FlClash-AiGuard/1.0'
    ..findProxy = (_) => 'PROXY 127.0.0.1:$port';
  var stage = AiTraceStage.proxyConnect;
  Future<TraceResponse> request() async {
    final request = await client.getUrl(
      Uri.https(target.host, '/cdn-cgi/trace'),
    );
    stage = AiTraceStage.http;
    request
      ..followRedirects = false
      ..persistentConnection = false
      ..headers.set(HttpHeaders.acceptHeader, 'text/plain');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      return (status: response.statusCode, body: '');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 16384) {
        throw const FormatException('Trace exceeds size limit');
      }
      bytes.addAll(chunk);
    }
    return (status: response.statusCode, body: utf8.decode(bytes));
  }

  try {
    return await request().timeout(timeout);
  } on TimeoutException {
    rethrow;
  } on TlsException catch (error) {
    throw _TraceFailure(AiTraceStage.tls, error);
  } on HttpException catch (error) {
    final status = RegExp(
      r'establish tunnel \((\d{3})',
    ).firstMatch(error.message)?[1];
    throw _TraceFailure(
      stage,
      error,
      status == null ? null : int.parse(status),
    );
  } catch (error) {
    throw _TraceFailure(stage, error);
  } finally {
    client.close(force: true);
  }
}

class AiExitObserver {
  AiExitObserver({
    this.timeout = const Duration(seconds: 8),
    TraceRequest request = _requestTrace,
  }) : _request = request;
  final Duration timeout;
  final TraceRequest _request;
  final _lastObservedIp = <AiTraceTarget, String>{};
  int _generation = 0;

  void resetBaseline() {
    _generation++;
    _lastObservedIp.clear();
  }

  Future<Map<AiTraceTarget, AiExitTraceResult>> probeTargets({
    required bool proxyRunning,
    required int? mixedPort,
  }) async {
    if (!proxyRunning ||
        mixedPort == null ||
        mixedPort < 1 ||
        mixedPort > 65535) {
      return Map.unmodifiable({
        for (final target in AiTraceTarget.values)
          target: AiExitTraceResult(
            target: target,
            stage: AiTraceStage.inactive,
          ),
      });
    }
    final generation = ++_generation;
    final traces = await Future.wait([
      for (final target in AiTraceTarget.values)
        _probe(target, mixedPort, generation),
    ]);
    return Map.unmodifiable({for (final trace in traces) trace.target: trace});
  }

  Future<AiExitTraceResult> _probe(
    AiTraceTarget target,
    int port,
    int generation,
  ) async {
    final timer = Stopwatch()..start();
    AiExitTraceResult failure(
      AiTraceStage stage, {
      Object? error,
      int? status,
    }) => AiExitTraceResult(
      target: target,
      stage: stage,
      error: error?.toString(),
      httpStatus: status,
      latencyMs: timer.elapsedMilliseconds,
    );
    try {
      final response = await _request(target, port, timeout).timeout(timeout);
      if (response.status != HttpStatus.ok) {
        return failure(AiTraceStage.http, status: response.status);
      }
      final values = <String, String>{};
      for (final line in const LineSplitter().convert(response.body)) {
        final equals = line.indexOf('=');
        if (equals > 0) {
          values[line.substring(0, equals)] = line.substring(equals + 1).trim();
        }
      }
      final ip = values['ip'];
      if (ip == null || InternetAddress.tryParse(ip) == null) {
        return failure(AiTraceStage.invalidTrace, status: response.status);
      }
      final previous = _lastObservedIp[target];
      final change = generation != _generation
          ? ExitIpChange.unknown
          : previous == null
          ? ExitIpChange.first
          : previous == ip
          ? ExitIpChange.same
          : ExitIpChange.changed;
      if (generation == _generation) _lastObservedIp[target] = ip;
      return AiExitTraceResult(
        target: target,
        stage: AiTraceStage.ok,
        ip: ip,
        countryCode: values['loc'],
        colo: values['colo'],
        ipChange: change,
        httpStatus: response.status,
        latencyMs: timer.elapsedMilliseconds,
      );
    } on _TraceFailure catch (error) {
      return failure(error.stage, error: error.error, status: error.status);
    } on TimeoutException catch (error) {
      return failure(AiTraceStage.timeout, error: error);
    } catch (error) {
      return failure(AiTraceStage.failed, error: error);
    }
  }

  Future<AiRouteSample> sampleAiConnections({
    required bool proxyRunning,
    required Future<List<TrackerInfo>> Function() readConnections,
  }) async {
    if (!proxyRunning) return const AiRouteSample();
    try {
      return sampleTrackerConnections(await readConnections().timeout(timeout));
    } catch (error) {
      return AiRouteSample(error: error.toString());
    }
  }

  Future<AiExitObservation> observe({
    required bool proxyRunning,
    required int? mixedPort,
    required Future<List<TrackerInfo>> Function() readConnections,
  }) async {
    final (traces, routeSample) = await (
      probeTargets(proxyRunning: proxyRunning, mixedPort: mixedPort),
      sampleAiConnections(
        proxyRunning: proxyRunning,
        readConnections: readConnections,
      ),
    ).wait;
    return AiExitObservation(
      checkedAt: DateTime.now(),
      proxyRunning: proxyRunning,
      mixedPort: mixedPort,
      traces: traces,
      routeSample: routeSample,
    );
  }
}

const _domains = {
  ...aiGuardDomains,
  'gemini.google.com',
  'generativelanguage.googleapis.com',
  'aistudio.google.com',
};

String? _aiHost(String raw) {
  final host = raw
      .toLowerCase()
      .replaceFirst(RegExp(r':\d+$'), '')
      .replaceFirst(RegExp(r'\.$'), '');
  return _domains.any((domain) => host == domain || host.endsWith('.$domain'))
      ? host
      : null;
}

AiRouteSample sampleTrackerConnections(List<TrackerInfo> connections) {
  final counts = {for (final kind in AiRouteKind.values) kind: 0};
  final items = <AiRouteItem>[];
  final others = <AiRouteItem>[];
  for (final connection in connections) {
    if (!connection.isActive) continue;
    final metadata = connection.metadata;
    final host = _aiHost(metadata.host) ?? _aiHost(metadata.remoteDestination);
    final isAi = host != null || connection.chains.contains(aiGuardGroupName);
    final app = trackerApp(metadata);
    final label = aiAppLabels[app.name];
    if (!isAi && label == null) continue;

    final outbound = connection.chains.firstOrNull?.trim().toUpperCase();
    final rule = connection.rule.toUpperCase();
    final kind = switch (outbound == null || outbound.isEmpty
        ? (const {'DIRECT', 'REJECT', 'REJECT-DROP'}.contains(rule) ? rule : '')
        : outbound) {
      'DIRECT' => AiRouteKind.direct,
      'REJECT' || 'REJECT-DROP' => AiRouteKind.rejected,
      '' || 'PASS' || 'COMPATIBLE' || 'DNS' => AiRouteKind.unknown,
      _ => AiRouteKind.proxy,
    };
    final item = AiRouteItem(
      kind: kind,
      host: host ?? connection.title,
      process: label ?? app.name,
      iconPath: app.iconPath,
      rule: connection.rule,
      chain: List.unmodifiable(connection.chains),
    );
    if (isAi) {
      counts[kind] = counts[kind]! + 1;
      items.add(item);
    } else {
      others.add(item);
    }
  }
  return AiRouteSample(
    sampled: true,
    sampledAt: DateTime.now(),
    proxyCount: counts[AiRouteKind.proxy]!,
    directCount: counts[AiRouteKind.direct]!,
    rejectedCount: counts[AiRouteKind.rejected]!,
    unknownCount: counts[AiRouteKind.unknown]!,
    items: List.unmodifiable(items),
    otherAppItems: List.unmodifiable(others),
  );
}
