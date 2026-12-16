import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/models/common.dart';

enum AiStopDecision { keep, retry, override }

class AiStopRisk {
  const AiStopRisk({
    this.apps = const [],
    this.hosts = const [],
    this.unknown = false,
  });
  final List<MacProcess> apps;
  final List<String> hosts;
  final bool unknown;
  bool get needsReview => unknown || apps.isNotEmpty || hosts.isNotEmpty;
}

class AiStopGuard {
  AiStopGuard({
    required this.readProcesses,
    required this.readConnections,
    required this.prompt,
    this.timeout = const Duration(seconds: 3),
  });

  final Future<List<MacProcess>> Function() readProcesses;
  final Future<List<TrackerInfo>> Function() readConnections;
  final Future<AiStopDecision> Function(AiStopRisk) prompt;
  final Duration timeout;
  bool _reviewing = false;

  Future<List<T>?> _read<T>(Future<List<T>> Function() read) async {
    try {
      return await read().timeout(timeout);
    } on Object {
      return null;
    }
  }

  Future<AiStopRisk> scan() async {
    final (processes, connections) = await (
      _read(readProcesses),
      _read(readConnections),
    ).wait;
    final sample = sampleTrackerConnections(connections ?? const []);
    final hosts = <String>{
      for (final item in [...sample.items, ...sample.otherAppItems])
        if (item.kind != AiRouteKind.rejected &&
            !guardProcessNames.contains(item.process.toLowerCase()) &&
            item.host.isNotEmpty)
          item.host,
    };
    return AiStopRisk(
      apps: [
        for (final app in processes ?? const <MacProcess>[])
          if (aiAppLabels.containsValue(app.label)) app,
      ],
      hosts: hosts.toList()..sort(),
      unknown: processes == null || connections == null,
    );
  }

  Future<bool> allow({required bool Function() current}) async {
    if (_reviewing) return false;
    _reviewing = true;
    try {
      while (current()) {
        final risk = await scan();
        if (!current()) return false;
        if (!risk.needsReview) return true;
        switch (await prompt(risk)) {
          case AiStopDecision.keep:
            return false;
          case AiStopDecision.retry:
            continue;
          case AiStopDecision.override:
            return current();
        }
      }
      return false;
    } finally {
      _reviewing = false;
    }
  }
}
