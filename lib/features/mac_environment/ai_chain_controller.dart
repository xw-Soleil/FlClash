import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

final aiChainFileProvider = FutureProvider<File>((ref) async {
  return File(p.join(await appPath.homeDirPath, 'ai-chain.json'));
});

final aiChainProvider = NotifierProvider<AiChainController, AiChain?>(
  AiChainController.new,
);

class AiChainController extends Notifier<AiChain?> {
  final _writes = SerialTaskScheduler();
  final _delayTests = SerialTaskScheduler();
  int _run = 0;

  @override
  AiChain? build() {
    ref.listen(runTimeProvider.select((value) => value != null), (_, running) {
      if (!running) _run++;
    });
    return null;
  }

  Future<void> preload() async {
    if (ref.read(safeModeProvider)) return;
    try {
      final file = await ref.read(aiChainFileProvider.future);
      final json = jsonDecode(await file.readAsString());
      state = AiChain.fromJson(json);
    } on PathNotFoundException {
      state = null;
    } on Object {
      state = const AiChain.invalid();
    }
  }

  Future<AiChainCatalog> loadCatalog({Set<int>? only}) => loadAiChainCatalog(
    profiles: ref.read(profilesProvider),
    readConfig: ref.read(coreHandlerProvider).readConfig,
    only: only,
  );

  Future<AiChainSetup> resolve(AiChain chain) async {
    if (chain.isValid) {
      try {
        final catalog = await loadCatalog(only: chain.profileIds);
        final route = catalog.resolve(chain);
        if (route != null) return AiChainSetup(chain.id, route);
      } on Object {
        // Never omit the strict adapter when a subscription cannot be read.
      }
    }
    return AiChainSetup(chain.id, null);
  }

  Future<List<int>> testDelay(AiChain chain) async {
    final strings = currentAppLocalizations;
    final run = _run;
    void checkRunning() {
      if (!ref.mounted || !ref.read(isStartProvider) || run != _run) {
        throw MessageException(strings.macEnvExitStopped);
      }
      if (ref.read(safeModeProvider)) throw MessageException(strings.safeMode);
    }

    checkRunning();
    final profiles = ref.read(profilesProvider);
    void checkSources() {
      checkRunning();
      final latest = ref.read(profilesProvider);
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      for (final id in chain.profileIds) {
        final original = profiles.getProfile(id);
        final source = latest.getProfile(id);
        final expiry = source?.subscriptionInfo?.expire ?? 0;
        if (original == null ||
            source == null ||
            original.type != source.type ||
            original.url != source.url ||
            original.lastUpdateDate != source.lastUpdateDate ||
            (original.subscriptionInfo?.expire ?? 0) != expiry ||
            (expiry > 0 && expiry <= now)) {
          throw MessageException(strings.aiChainUnavailable);
        }
      }
    }

    return _delayTests.run(() async {
      checkSources();
      final setup = await resolve(chain);
      if (setup.route == null) {
        throw MessageException(strings.aiChainUnavailable);
      }
      checkSources();
      final results = await ref
          .read(coreHandlerProvider)
          .testAiChainDelay(setup);
      checkSources();
      return results;
    });
  }

  Future<void> save(AiChain? next) => _writes.run(() async {
    final strings = currentAppLocalizations;
    if (ref.read(safeModeProvider)) throw MessageException(strings.safeMode);
    if (next != null && (await resolve(next)).route == null) {
      throw MessageException(strings.aiChainUnavailable);
    }
    final file = await ref.read(aiChainFileProvider.future);
    if (next == null) {
      await file.safeDelete();
    } else {
      await writeEnvironmentJson(file, next.toJson());
    }
    state = next;
    if (!ref.read(aiGuardActiveProvider)) return;
    final success = await ref
        .read(setupActionProvider.notifier)
        .applyProfile(force: true);
    if (!success) throw MessageException(strings.aiChainSaveFailed);
  });
}

typedef AiChainSources = ({String id, String revision});

final aiChainSourcesProvider = Provider<AiChainSources?>((ref) {
  final chain = ref.watch(aiChainProvider);
  if (chain == null || !ref.watch(aiGuardActiveProvider)) return null;
  final profiles = ref.watch(profilesProvider);
  final now = DateTime.now();
  DateTime? nextExpiry;
  final versions = <Object>[];
  for (final id in chain.profileIds) {
    final source = profiles.getProfile(id);
    if (source == null) continue;
    final seconds = source.subscriptionInfo?.expire ?? 0;
    final expiry = seconds > 0 && seconds <= 8640000000000
        ? DateTime.fromMillisecondsSinceEpoch(seconds * 1000)
        : null;
    final expired = expiry != null && !expiry.isAfter(now);
    if (expiry != null &&
        !expired &&
        (nextExpiry == null || expiry.isBefore(nextExpiry))) {
      nextExpiry = expiry;
    }
    versions.add((
      id,
      source.type,
      source.lastUpdateDate,
      source.url.toMd5(),
      seconds,
      expired,
    ));
  }
  if (nextExpiry != null) {
    final timer = Timer(nextExpiry.difference(now), () => ref.invalidateSelf());
    ref.onDispose(timer.cancel);
  }
  return (id: chain.id, revision: '$versions');
});

typedef AiChainReport = ({String id, String now});

final aiChainReportProvider = StreamProvider.autoDispose<AiChainReport?>((ref) {
  final chain = ref.watch(aiChainProvider);
  if (chain == null ||
      !ref.watch(aiGuardActiveProvider) ||
      !ref.watch(isStartProvider)) {
    return const Stream.empty();
  }
  final core = ref.watch(coreHandlerProvider);
  final reports = StreamController<AiChainReport?>();
  var polling = false;
  Future<void> poll() async {
    if (polling || reports.isClosed) return;
    polling = true;
    try {
      final report = await core.aiChainStatus();
      if (!reports.isClosed) reports.add(report);
    } on Object {
      if (!reports.isClosed) reports.add(null);
    } finally {
      polling = false;
    }
  }

  final timer = Timer.periodic(
    const Duration(seconds: 2),
    (_) => unawaited(poll()),
  );
  ref.onDispose(() {
    timer.cancel();
    unawaited(reports.close());
  });
  unawaited(poll());
  return reports.stream.distinct();
});

final aiChainActiveIndexProvider = Provider.autoDispose<int?>((ref) {
  final chain = ref.watch(aiChainProvider);
  if (chain == null || !chain.isValid) return null;
  final report = ref.watch(aiChainReportProvider);
  final status = report.value;
  if (report.isLoading || status == null || status.id != chain.id) return null;
  final match = RegExp(r'^AI#([1-8])$').firstMatch(status.now);
  if (match == null) return null;
  final index = int.parse(match[1]!) - 1;
  return index < chain.fronts.length ? index : null;
});
