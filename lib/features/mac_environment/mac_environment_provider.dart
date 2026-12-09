import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/exit_ip_geo.dart';
import 'package:fl_clash/features/mac_environment/mac_diagnostics_service.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

final macEnvironmentControllerProvider =
    FutureProvider<MacEnvironmentController>((ref) async {
      final adapter = ProcessMacSettingsAdapter(
        readOnly: ref.watch(safeModeProvider),
      );
      return MacEnvironmentController(await appPath.homeDirPath, adapter);
    });

final browserLanguageVerifierProvider = Provider(
  (_) => BrowserLanguageVerifier(),
);
final aiExitObserverProvider = Provider((_) => AiExitObserver());
final exitIpGeoResolverProvider = Provider((_) => ExitIpGeoResolver());
final macDiagnosticsServiceProvider = Provider(
  (ref) => MacDiagnosticsService(observer: ref.watch(aiExitObserverProvider)),
);
final cleanIpUrlOpenerProvider = Provider<Future<void> Function(Uri)>(
  (_) => (url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw MessageException(currentAppLocalizations.serviceFailed);
    }
  },
);
final macEnvironmentProvider =
    NotifierProvider<MacEnvironmentNotifier, MacEnvironmentState>(
      MacEnvironmentNotifier.new,
    );

const _aiTargets = [
  ServiceTarget.claude,
  ServiceTarget.chatgpt,
  ServiceTarget.gemini,
];

final _probeSubscription = Provider.autoDispose((ref) {
  final ips = ref.read(outboundIpProbeProvider.notifier)..watch(routedOutbound);
  final services = ref.read(serviceStatusProvider.notifier);
  for (final target in _aiTargets) {
    services.watch(target);
  }
  ref.onDispose(() {
    ips.unwatch(routedOutbound);
    for (final target in _aiTargets) {
      services.unwatch(target);
    }
  });
  return () {
    ips.refresh([routedOutbound]);
    services.refresh(_aiTargets);
  };
});

typedef EnvironmentVerification = ({
  IpInfo? exit,
  Map<ServiceTarget, ProbeEntry<ServiceCheck>> services,
  void Function() refresh,
});

final environmentVerificationProvider =
    Provider.autoDispose<EnvironmentVerification>((ref) {
      final refresh = ref.watch(_probeSubscription);
      final exit = ref.watch(
        outboundIpProbeProvider.select((s) => s.valueOf(routedOutbound)),
      );
      final services = ref.watch(serviceStatusProvider);
      return (
        exit: exit,
        services: {for (final t in _aiTargets) t: services.entryOf(t)},
        refresh: refresh,
      );
    });

class MacEnvironmentState {
  const MacEnvironmentState({
    this.snapshot,
    this.services = const [],
    this.profiles = const [],
    this.selectedService,
    this.profile,
    this.dns,
    this.results = const [],
    this.busy = false,
    this.notice,
    this.error,
    this.report,
    this.prefs = const EnvironmentGuardPrefs(),
    this.observation,
    this.observing = false,
    this.detectedExitProfile,
    this.resolvingExitGeo = false,
    this.diagnostics,
    this.diagnosing = false,
    this.runningAiApps = const [],
    this.conflictProxyApps = const [],
  });
  final EnvironmentSnapshot? snapshot;
  final List<String> services;
  final List<String> profiles;
  final String? selectedService;
  final String? profile;
  final List<String>? dns;
  final List<DnsProbeResult> results;
  final bool busy;
  final String? notice;
  final String? error;
  final EnvironmentRecoveryReport? report;
  final EnvironmentGuardPrefs prefs;
  final AiExitObservation? observation;
  final bool observing;
  final EnvironmentProfile? detectedExitProfile;
  final bool resolvingExitGeo;
  final MacDiagnosticReport? diagnostics;
  final bool diagnosing;
  final List<String> runningAiApps;
  final List<String> conflictProxyApps;
  bool get hasPendingRestore => snapshot?.journal.original.isNotEmpty ?? false;

  static const _keep = Object();
  MacEnvironmentState copyWith({
    EnvironmentSnapshot? snapshot,
    List<String>? services,
    List<String>? profiles,
    Object? selectedService = _keep,
    Object? profile = _keep,
    Object? dns = _keep,
    List<DnsProbeResult>? results,
    bool? busy,
    Object? notice = _keep,
    Object? error = _keep,
    EnvironmentRecoveryReport? report,
    EnvironmentGuardPrefs? prefs,
    Object? observation = _keep,
    bool? observing,
    Object? detectedExitProfile = _keep,
    bool? resolvingExitGeo,
    MacDiagnosticReport? diagnostics,
    bool? diagnosing,
    List<String>? runningAiApps,
    List<String>? conflictProxyApps,
  }) => MacEnvironmentState(
    snapshot: snapshot ?? this.snapshot,
    services: services ?? this.services,
    profiles: profiles ?? this.profiles,
    selectedService: identical(selectedService, _keep)
        ? this.selectedService
        : selectedService as String?,
    profile: identical(profile, _keep) ? this.profile : profile as String?,
    dns: identical(dns, _keep) ? this.dns : dns as List<String>?,
    results: results ?? this.results,
    busy: busy ?? this.busy,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    error: identical(error, _keep) ? this.error : error as String?,
    report: report ?? this.report,
    prefs: prefs ?? this.prefs,
    observation: identical(observation, _keep)
        ? this.observation
        : observation as AiExitObservation?,
    observing: observing ?? this.observing,
    detectedExitProfile: identical(detectedExitProfile, _keep)
        ? this.detectedExitProfile
        : detectedExitProfile as EnvironmentProfile?,
    resolvingExitGeo: resolvingExitGeo ?? this.resolvingExitGeo,
    diagnostics: diagnostics ?? this.diagnostics,
    diagnosing: diagnosing ?? this.diagnosing,
    runningAiApps: runningAiApps ?? this.runningAiApps,
    conflictProxyApps: conflictProxyApps ?? this.conflictProxyApps,
  );

  MacEnvironmentState activity({
    bool busy = false,
    String? error,
    String? notice,
    List<DnsProbeResult>? results,
    EnvironmentRecoveryReport? report,
  }) => copyWith(
    results: results,
    busy: busy,
    error: error,
    notice: notice,
    report: report,
  );
}

class MacEnvironmentNotifier extends Notifier<MacEnvironmentState> {
  int _observationId = 0;
  int _geoId = 0;
  OutboundIpProbe? _watchedProbe;
  String? _lastAutoSyncedKey;
  EnvironmentProfile? _appliedProfile;

  void _syncOutboundWatch(bool want) {
    if ((_watchedProbe != null) == want) return;
    if (want) {
      final probe = ref.read(outboundIpProbeProvider.notifier);
      _watchedProbe = probe;
      probe.watch(routedOutbound);
    } else {
      final probe = _watchedProbe;
      _watchedProbe = null;
      probe?.unwatch(routedOutbound);
    }
  }

  @override
  MacEnvironmentState build() {
    ref.onDispose(() {
      final probe = _watchedProbe;
      _watchedProbe = null;
      probe?.unwatch(routedOutbound);
    });
    ref.listen(runTimeProvider.select((value) => value != null), (
      previous,
      running,
    ) {
      if (previous != true || running) return;
      _lastAutoSyncedKey = null;
      _resetObservation();
      if (state.prefs.autoRestoreOnStop &&
          state.hasPendingRestore &&
          !ref.read(safeModeProvider) &&
          !state.busy) {
        unawaited(restore());
      }
    });
    ref.listen(
      outboundIpProbeProvider.select((s) => s.valueOf(routedOutbound)),
      (previous, next) {
        if (previous?.ip == next?.ip) return;
        if (previous != null &&
            ref.read(runTimeProvider) != null &&
            (state.observing || state.observation?.proxyRunning == true)) {
          _resetObservation(resetBaseline: false);
          unawaited(refreshObservation());
        } else {
          unawaited(_resolveActiveExitProfile(routedExit: next));
        }
      },
    );
    return const MacEnvironmentState();
  }

  void _resetObservation({bool resetBaseline = true}) {
    _observationId++;
    _geoId++;
    if (resetBaseline) ref.read(aiExitObserverProvider).resetBaseline();
    state = state.copyWith(
      observing: false,
      observation: null,
      resolvingExitGeo: false,
      detectedExitProfile: null,
    );
  }

  Future<MacEnvironmentController> get _controller =>
      ref.read(macEnvironmentControllerProvider.future);

  Future<void> _load({
    String? service,
    String? profile,
    bool selectProfile = false,
  }) async {
    final controller = await _controller;
    final adapter = controller.adapter;
    final snapshot = await controller.current();
    final errors = [
      for (final e in snapshot.errors.entries) '${e.key} — ${e.value}',
    ];
    var services = <String>[];
    var profiles = <String>[];
    try {
      services = await adapter.listNetworkServices();
    } catch (error) {
      errors.add(error.toString());
    }
    try {
      profiles = adapter.listChromeProfiles();
    } catch (error) {
      errors.add(error.toString());
    }
    final wanted = service ?? state.selectedService;
    final selected = services.contains(wanted) ? wanted : services.firstOrNull;
    final wantedProfile = selectProfile ? profile : state.profile;
    List<String>? dns;
    if (selected != null) {
      try {
        dns = (await adapter.read('dns:$selected') as List).cast<String>();
      } catch (error) {
        errors.add(error.toString());
      }
    }
    Future<List<String>> scan(Future<List<String>> Function() detect) async {
      try {
        return await detect();
      } catch (error) {
        errors.add(error.toString());
        return [];
      }
    }

    final (prefs, apps, conflicts) = await (
      controller.readPrefs(),
      scan(adapter.detectRunningAiApps),
      scan(adapter.detectConflictProxyApps),
    ).wait;
    _syncOutboundWatch(prefs.autoMatchExitIp);
    state = state.copyWith(
      prefs: prefs,
      runningAiApps: apps,
      conflictProxyApps: conflicts,
      results: const <DnsProbeResult>[],
      snapshot: snapshot,
      services: services,
      profiles: profiles,
      selectedService: selected,
      dns: dns,
      profile: profiles.contains(wantedProfile) ? wantedProfile : null,
      busy: true,
      error: errors.isEmpty ? null : errors.join('\n'),
      report: state.report,
    );
  }

  Future<void> _run(
    Future<void> Function() action, {
    bool reload = false,
    String? notice,
    Future<bool> Function()? allowed,
  }) async {
    if (state.busy) return;
    state = state.activity(busy: true);
    String? error;
    var proceed = allowed == null;
    try {
      proceed = allowed == null || await allowed();
      if (proceed) await action();
    } catch (e) {
      error = e.toString();
    } finally {
      if (reload && proceed) {
        try {
          await _load();
        } catch (e) {
          error = [?error, e.toString()].join('\n');
        }
      }
      final messages = {?error, ?state.error};
      state = state.activity(
        error: messages.isEmpty ? null : messages.join('\n'),
        notice: messages.isEmpty && proceed ? notice : null,
      );
    }
  }

  Future<void> refresh() async {
    await _run(_load);
    await refreshObservation();
  }

  Future<void> selectService(String service) =>
      _run(() => _load(service: service));
  Future<void> selectProfile(String? profile) =>
      _run(() => _load(profile: profile, selectProfile: true));

  Future<bool> _allowed(Future<bool> Function(List<String>)? confirm) async {
    if (!state.prefs.stopGuardEnabled || confirm == null) return true;
    final apps = await (await _controller).adapter.detectRunningAiApps();
    return apps.isEmpty || await confirm(apps);
  }

  Future<void> applyRegion(
    EnvironmentRegion region, {
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) => applyProfile(
    EnvironmentProfile.fromRegion(region),
    confirmStopGuard: confirmStopGuard,
  );

  Future<void> applyProfile(
    EnvironmentProfile profile, {
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) => _run(
    () async {
      await (await _controller).applyProfile(
        profile,
        chromeProfile: state.profile,
        chromeLanguageMode: state.prefs.chromeLanguageMode,
      );
      _appliedProfile = profile;
      _resetObservation();
      unawaited(refreshObservation());
    },
    allowed: () => _allowed(confirmStopGuard),
    reload: true,
    notice: currentAppLocalizations.done,
  );

  Future<void> syncToExitIp({
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) async {
    if (state.detectedExitProfile == null) {
      await _resolveActiveExitProfile(autoMatch: false);
    }
    final profile = state.detectedExitProfile;
    if (profile == null) {
      final strings = currentAppLocalizations;
      throw MessageException('${strings.outboundIp}: ${strings.noData}');
    }
    await applyProfile(profile, confirmStopGuard: confirmStopGuard);
  }

  Future<void> enableNetworkTime() => _run(
    () async => (await _controller).enableNetworkTime(),
    reload: true,
    notice: currentAppLocalizations.done,
  );

  Future<void> configureDns(String service, String text) => _run(
    () async => (await _controller).setServiceDns(service, text),
    reload: true,
    notice: currentAppLocalizations.done,
  );

  Future<void> restore({
    String? exactKey,
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) => _run(
    () async {
      await (await _controller).restore(exactKey: exactKey);
      _resetObservation();
      unawaited(refreshObservation());
    },
    allowed: () => _allowed(confirmStopGuard),
    reload: true,
    notice: currentAppLocalizations.restoreSuccess,
  );

  Future<void> testDns() => _run(() async {
    final dns = state.dns;
    if (dns == null) return;
    final results = await (await _controller).adapter.testDnsResolution(dns);
    state = state.activity(busy: true, results: results);
  });

  Future<void> openBrowser() => _run(
    () => ref
        .read(browserLanguageVerifierProvider)
        .open(
          state.snapshot?.targetRegion,
          profile: _browserProfile,
          chromeProfile: state.profile,
        ),
  );

  EnvironmentProfile? get _browserProfile {
    final snapshot = state.snapshot;
    final country = snapshot?.journal.countryCode;
    final zone = snapshot?.targetTimezone;
    final language = snapshot?.targetLanguage;
    final detected = state.detectedExitProfile;
    if (country == null || zone == null || language == null) return detected;
    for (final profile in [_appliedProfile, detected]) {
      if (profile != null &&
          profile.countryCode == country &&
          profile.timezone == zone &&
          profile.language == language) {
        return profile;
      }
    }
    return EnvironmentProfile(
      countryCode: country,
      timezone: zone,
      language: language,
      regionCode: snapshot?.journal.region,
    );
  }

  Future<void> _savePrefs(EnvironmentGuardPrefs prefs) => _run(() async {
    await (await _controller).savePrefs(prefs);
    _syncOutboundWatch(prefs.autoMatchExitIp);
    state = state.copyWith(prefs: prefs);
  });
  Future<void> setAutoRestoreOnStop(bool value) =>
      _savePrefs(state.prefs.copyWith(autoRestoreOnStop: value));
  Future<void> setAutoMatchExitIp(bool value) async {
    await _savePrefs(state.prefs.copyWith(autoMatchExitIp: value));
    if (value && state.prefs.autoMatchExitIp) await _resolveActiveExitProfile();
  }

  Future<void> setStopGuardEnabled(bool value) =>
      _savePrefs(state.prefs.copyWith(stopGuardEnabled: value));
  Future<void> setChromeLanguageMode(ChromeLanguageMode mode) =>
      _savePrefs(state.prefs.copyWith(chromeLanguageMode: mode));

  Future<List<TrackerInfo>> _connections() => ref
      .read(coreHandlerProvider)
      .getConnectionsWith((connections) => connections);

  Future<void> refreshObservation() async {
    if (state.observing) return;
    final id = ++_observationId;
    state = state.copyWith(observing: true);
    try {
      final result = await ref
          .read(aiExitObserverProvider)
          .observe(
            proxyRunning: ref.read(runTimeProvider) != null,
            mixedPort: ref.read(patchClashConfigProvider).mixedPort,
            readConnections: _connections,
          );
      if (ref.mounted && id == _observationId) {
        state = state.copyWith(observation: result);
      }
    } catch (error) {
      if (ref.mounted && id == _observationId) {
        state = state.copyWith(error: error.toString());
      }
    } finally {
      if (ref.mounted && id == _observationId) {
        state = state.copyWith(observing: false);
        await _resolveActiveExitProfile();
      }
    }
  }

  Future<void> _resolveActiveExitProfile({
    IpInfo? routedExit,
    bool autoMatch = true,
  }) async {
    final id = ++_geoId;
    final running = ref.read(runTimeProvider) != null;
    final routed =
        routedExit ?? ref.read(outboundIpProbeProvider).valueOf(routedOutbound);
    final traces = state.observation?.traces;
    final trace = running
        ? [traces?[AiTraceTarget.claude], traces?[AiTraceTarget.chatgpt]]
              .whereType<AiExitTraceResult>()
              .where((trace) => trace.ok)
              .firstOrNull
        : null;
    final ip = trace?.ip ?? routed?.ip;
    if (ip == null) {
      state = state.copyWith(
        detectedExitProfile: null,
        resolvingExitGeo: false,
      );
      return;
    }
    state = state.copyWith(
      resolvingExitGeo: true,
      detectedExitProfile: state.detectedExitProfile?.exitIp == ip
          ? state.detectedExitProfile
          : null,
    );
    final profile = await ref
        .read(exitIpGeoResolverProvider)
        .resolve(
          ip: ip,
          fallbackCountryCode: trace == null
              ? routed?.countryCode
              : trace.countryCode,
          proxyRunning: running,
          mixedPort: ref.read(patchClashConfigProvider).mixedPort,
          source: trace?.target.label ?? 'Outbound',
        );
    if (!ref.mounted || id != _geoId) return;
    state = state.copyWith(
      detectedExitProfile: profile,
      resolvingExitGeo: false,
    );
    final currentTz = state.snapshot?.currentTimezone;
    if (autoMatch &&
        profile != null &&
        state.prefs.autoMatchExitIp &&
        running &&
        !ref.read(safeModeProvider) &&
        !state.busy &&
        currentTz != null &&
        currentTz != profile.timezone) {
      final key = '${profile.exitIp}|${profile.timezone}';
      if (_lastAutoSyncedKey != key) {
        _lastAutoSyncedKey = key;
        unawaited(applyProfile(profile));
      }
    }
  }

  Future<void> runDiagnostics() async {
    if (state.diagnosing) return;
    state = state.copyWith(diagnosing: true);
    try {
      final controller = await _controller;
      final config = ref.read(patchClashConfigProvider);
      final report = await ref
          .read(macDiagnosticsServiceProvider)
          .run(
            proxyRunning: ref.read(runTimeProvider) != null,
            mixedPort: config.mixedPort,
            tunEnabled: config.tun.enable,
            systemProxyEnabled: ref.read(networkSettingProvider).systemProxy,
            adapter: controller.adapter,
            readSnapshot: controller.current,
            activeExitProfile: state.detectedExitProfile,
            currentDns: state.dns,
            readConnections: _connections,
          );
      if (ref.mounted) state = state.copyWith(diagnostics: report);
    } catch (error) {
      if (ref.mounted) state = state.copyWith(error: error.toString());
    } finally {
      if (ref.mounted) state = state.copyWith(diagnosing: false);
    }
  }

  Future<void> scanProcesses() => _run(() async {
    final adapter = (await _controller).adapter;
    final (apps, conflicts) = await (
      adapter.detectRunningAiApps(),
      adapter.detectConflictProxyApps(),
    ).wait;
    state = state.copyWith(runningAiApps: apps, conflictProxyApps: conflicts);
  });

  Future<void> openCleanIpCheck() => _run(
    () =>
        ref.read(cleanIpUrlOpenerProvider)(Uri.https('cleanip.io', '/claude')),
  );

  Future<EnvironmentRecoveryReport?> forceRecoverAndDisconnect(
    Future<RecoveryConfirmation> Function(List<String>) confirm,
  ) async {
    EnvironmentRecoveryReport? report;
    await _run(() async {
      if (ref.read(safeModeProvider)) {
        throw MessageException(currentAppLocalizations.safeMode);
      }
      List<String> apps;
      try {
        apps = await (await _controller).adapter.detectRunningAiApps();
      } catch (_) {
        apps = [];
      }
      final decision = await confirm(apps);
      if (!decision.confirmed) return;
      final strings = currentAppLocalizations;
      final steps = <EnvironmentRecoveryStep>[];
      Future<void> step(String label, FutureOr<void> Function() action) async {
        try {
          await action();
          steps.add(EnvironmentRecoveryStep(label));
        } catch (error) {
          steps.add(EnvironmentRecoveryStep(label, error: error.toString()));
        }
      }

      if (decision.terminateAiApps) {
        await step('Claude / ChatGPT', () async {
          await (await _controller).adapter.terminateAiDesktopApps(apps);
        });
      }
      await step(strings.core, () async {
        if (!await ref.read(setupActionProvider.notifier).setRunning(false)) {
          throw MessageException(strings.serviceFailed);
        }
      });
      await step(
        strings.systemProxy,
        () => ref
            .read(networkSettingProvider.notifier)
            .update((s) => s.copyWith(systemProxy: false)),
      );
      await step('${strings.systemProxy} (macOS)', () async {
        final adapter = (await _controller).adapter;
        final services = state.services.isEmpty
            ? await adapter.listNetworkServices()
            : state.services;
        final active = await adapter.servicesWithActiveSystemProxy(services);
        if (active.isNotEmpty) await adapter.clearSystemProxies(active);
      });
      await step(
        strings.tun,
        () => ref
            .read(patchClashConfigProvider.notifier)
            .update((s) => s.copyWith.tun(enable: false)),
      );
      await step(
        strings.macEnvRestore,
        () async => (await _controller).restore(),
      );
      report = EnvironmentRecoveryReport(steps);
      _resetObservation();
      state = state.activity(busy: true, report: report);
      await _load();
      unawaited(refreshObservation());
    });
    return report;
  }
}
