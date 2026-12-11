import 'dart:async';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_exit.dart';
import 'package:fl_clash/features/mac_environment/exit_ip_geo.dart';
import 'package:fl_clash/features/mac_environment/mac_diagnostics_service.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/foundation.dart';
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

final guardNetworkChecksProvider = Provider<GuardNetworkChecks>((ref) {
  final guarded = ref.watch(aiGuardActiveProvider);
  final (tun, ipv6Off) = ref.watch(
    patchClashConfigProvider.select(
      (config) => (
        config.tun.enable,
        config.generalOverrideKeys.contains(GeneralOverrideKey.ipv6) &&
            !config.ipv6,
      ),
    ),
  );
  return GuardNetworkChecks(
    tun: tun || guarded,
    ipv6Off: ipv6Off || guarded,
    systemProxy: ref.watch(
      networkSettingProvider.select((setting) => setting.systemProxy),
    ),
    guarded: guarded,
    aiExit: guarded ? aiGuardExitOf(ref.watch(groupsProvider)) : null,
  );
});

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
  Map<ServiceTarget, ProbeEntry<ServiceCheck>> services,
  void Function() refresh,
});

final environmentVerificationProvider =
    Provider.autoDispose<EnvironmentVerification>((ref) {
      final refresh = ref.watch(_probeSubscription);
      final services = ref.watch(serviceStatusProvider);
      return (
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
    this.chromeLanguages = const {},
    this.cutOff,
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

  /// The first language each Chrome profile sets for itself; a profile that
  /// sets none follows the system and is left out.
  final Map<String, String> chromeLanguages;

  /// Set while the Core is down under the guard and Claude is kept closed,
  /// with which of Claude desktop and Claude Code were killed so far.
  final List<String>? cutOff;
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
    Map<String, String>? chromeLanguages,
    Object? cutOff = _keep,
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
    chromeLanguages: chromeLanguages ?? this.chromeLanguages,
    cutOff: identical(cutOff, _keep) ? this.cutOff : cutOff as List<String>?,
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
  var _asking = false;
  EnvironmentProfile? _appliedProfile;
  Timer? _observeTimer;
  Timer? _restoreTimer;
  Timer? _cutOffTimer;
  DateTime? _autoRestartedAt;
  final _seeded = <int>{};
  var _started = false;
  var _exiting = false;

  /// How often Claude is looked for and killed while the Core is down.
  @visibleForTesting
  Duration cutOffInterval = const Duration(seconds: 2);

  /// A Core that dies again this soon after the guard restarted it stays down.
  @visibleForTesting
  Duration autoRestartWindow = const Duration(minutes: 1);

  @visibleForTesting
  Duration observeInterval = const Duration(seconds: 120);

  /// A Core restart reports a stop first; the wait lets it report the start.
  @visibleForTesting
  Duration restoreDelay = const Duration(seconds: 2);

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
      _observeTimer?.cancel();
      _restoreTimer?.cancel();
      _cutOffTimer?.cancel();
    });
    ref.listen(groupsProvider, (_, groups) => _seedAiExit(groups));
    ref.listen(runTimeProvider.select((value) => value != null), (
      previous,
      running,
    ) {
      _syncObserveTimer();
      if (running) {
        _endCutOff();
        _restoreTimer?.cancel();
        if (state.prefs.enabled) unawaited(refreshObservation());
        return;
      }
      if (previous != true) return;
      _lastAutoSyncedKey = null;
      _resetObservation();
      _scheduleRestore();
    });
    ref.listen(
      outboundIpProbeProvider.select((s) => s.valueOf(routedOutbound)),
      (previous, next) {
        if (previous == null || previous.ip == next?.ip || !_running) return;
        if (state.observing || state.observation?.proxyRunning == true) {
          _resetObservation(resetBaseline: false);
          unawaited(refreshObservation());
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
    final chromeLanguages = <String, String>{};
    for (final name in profiles) {
      try {
        final own = (await adapter.read('chrome:$name') as String?)
            ?.split(',')
            .first
            .trim();
        if (own != null && own.isNotEmpty) chromeLanguages[name] = own;
      } catch (_) {
        continue;
      }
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
    _syncOutboundWatch(prefs.enabled);
    _publishActive(prefs);
    state = state.copyWith(
      prefs: prefs,
      runningAiApps: apps,
      conflictProxyApps: conflicts,
      chromeLanguages: chromeLanguages,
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
    FutureOr<String?> Function()? notice,
  }) async {
    if (state.busy) return;
    state = state.activity(busy: true);
    String? error;
    try {
      await action();
    } catch (e) {
      error = e.toString();
    } finally {
      if (reload) {
        try {
          await _load();
        } catch (e) {
          error = [?error, e.toString()].join('\n');
        }
      }
      final messages = {?error, ?state.error};
      state = state.activity(
        error: messages.isEmpty ? null : messages.join('\n'),
        notice: messages.isEmpty ? await notice?.call() : null,
      );
    }
  }

  /// An app opened before the change keeps the old language and time zone.
  Future<String> _doneWithReminder(String done) async {
    final apps = state.runningAiApps;
    return apps.isEmpty
        ? done
        : '$done\n${currentAppLocalizations.macEnvReopenApps(apps.join(', '))}';
  }

  /// Loads the saved switch at launch. A change a previous run left applied
  /// stays as it is: only the proxy stopping, the switch or the user's own
  /// restore puts it back.
  Future<void> start() async {
    if (_started) return;
    _started = true;
    await _run(() async {
      await (await _controller).settle();
      await _load();
    });
    _syncObserveTimer();
    if (state.prefs.enabled) await refreshObservation();
  }

  bool get _running => ref.read(runTimeProvider) != null;

  bool get _restoreOwed =>
      !_exiting &&
      state.prefs.enabled &&
      state.hasPendingRestore &&
      !_running &&
      !ref.read(safeModeProvider) &&
      !ref.read(setupActionProvider.notifier).wantsRunning;

  void _scheduleRestore() {
    _restoreTimer?.cancel();
    if (!_restoreOwed) return;
    _restoreTimer = Timer(restoreDelay, () {
      if (state.busy) return _scheduleRestore();
      if (_restoreOwed) {
        unawaited(restore(cause: GuardRestoreCause.proxyStopped));
      }
    });
  }

  void _syncObserveTimer() {
    final want = state.prefs.enabled && _running;
    if (want == (_observeTimer != null)) return;
    _observeTimer?.cancel();
    _observeTimer = want
        ? Timer.periodic(
            observeInterval,
            (_) => unawaited(refreshObservation()),
          )
        : null;
  }

  /// Leaves the password prompt behind instead of holding the exit for it;
  /// what it does not put back stays in the journal for the next launch.
  Future<void> restoreOnExit() async {
    final owed =
        state.prefs.enabled &&
        state.hasPendingRestore &&
        !ref.read(safeModeProvider);
    _exiting = true;
    _observeTimer?.cancel();
    _restoreTimer?.cancel();
    _endCutOff();
    if (owed) await (await _controller).restoreOnExit();
  }

  Future<void> refresh() async {
    await _run(_load);
    await refreshObservation();
  }

  Future<void> selectService(String service) =>
      _run(() => _load(service: service));
  Future<void> selectProfile(String? profile) =>
      _run(() => _load(profile: profile, selectProfile: true));

  Future<void> applyRegion(EnvironmentRegion region) =>
      applyProfile(EnvironmentProfile.fromRegion(region));

  Future<void> applyProfile(EnvironmentProfile profile) => _run(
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
    reload: true,
    notice: () => _doneWithReminder(currentAppLocalizations.done),
  );

  Future<void> syncToExitIp() async {
    if (state.detectedExitProfile == null) {
      await _resolveActiveExitProfile(autoMatch: false);
    }
    final profile = state.detectedExitProfile;
    if (profile == null) {
      final strings = currentAppLocalizations;
      throw MessageException('${strings.outboundIp}: ${strings.noData}');
    }
    await applyProfile(profile);
  }

  Future<void> configureDns(String service, String text) => _run(
    () async => (await _controller).setServiceDns(service, text),
    reload: true,
    notice: () => currentAppLocalizations.done,
  );

  /// A restore that moves the time zone or language says so in a dialog,
  /// with [cause] telling an automatic one from the user's own.
  Future<void> restore({
    String? exactKey,
    GuardRestoreCause cause = GuardRestoreCause.manual,
  }) {
    final before = state.snapshot;
    return _run(
      () async {
        await (await _controller).restore(exactKey: exactKey);
        _resetObservation();
        unawaited(refreshObservation());
      },
      reload: true,
      notice: () async {
        final change = guardChangeBetween(before, state.snapshot);
        if (exactKey != null || change.movesNothing) {
          return _doneWithReminder(currentAppLocalizations.restoreSuccess);
        }
        unawaited(
          ref
              .read(guardPromptsProvider)
              .restored(cause, change, state.runningAiApps),
        );
        return null;
      },
    );
  }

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
    _syncOutboundWatch(prefs.enabled);
    _publishActive(prefs);
    state = state.copyWith(prefs: prefs);
  });

  void _publishActive(EnvironmentGuardPrefs prefs) {
    ref.read(aiGuardActiveProvider.notifier).value =
        system.isMacOS && prefs.enabled && !ref.read(safeModeProvider);
  }

  /// Reads the switch before the proxy first starts, so a launch that starts
  /// it runs the guard's rules and TUN from the first connection.
  Future<void> preloadPrefs() async {
    try {
      final prefs = await (await _controller).readPrefs();
      _publishActive(prefs);
      state = state.copyWith(prefs: prefs);
    } catch (error) {
      commonPrint.log(
        'AI guard settings unavailable: ${compactError(error)}',
        logLevel: LogLevel.warning,
      );
    }
  }

  /// The guard's group starts on the proxy the profile's own AI group
  /// reaches, once per profile, and only while nothing is picked in it.
  void _seedAiExit(List<Group> groups) {
    final profile = ref.read(currentProfileProvider);
    if (profile == null ||
        !ref.read(aiGuardActiveProvider) ||
        profile.selectedMap.containsKey(aiGuardGroupName) ||
        _seeded.contains(profile.id)) {
      return;
    }
    final seed = aiGuardExitSeed(groups);
    if (seed == null) return;
    _seeded.add(profile.id);
    unawaited(
      ref
          .read(proxiesActionProvider.notifier)
          .changeProxy(groupName: aiGuardGroupName, proxyName: seed),
    );
  }

  void openAiExitGroup() {
    ref
        .read(proxiesActionProvider.notifier)
        .updateCurrentGroupName(aiGuardGroupName);
    ref.read(currentPageLabelProvider.notifier).toPage(PageLabel.proxies);
  }

  /// With the TUN gone, Claude would reach out directly: it is killed now
  /// and again whenever it comes back, until the proxy runs again. The Core
  /// is restarted once; one that dies again within [autoRestartWindow] is
  /// left for the user.
  Future<void> onCoreCrashed() async {
    if (_exiting ||
        !ref.read(aiGuardActiveProvider) ||
        !ref.read(setupActionProvider.notifier).wantsRunning) {
      return;
    }
    state = state.copyWith(cutOff: state.cutOff ?? const <String>[]);
    _cutOffTimer?.cancel();
    _cutOffTimer = Timer.periodic(
      cutOffInterval,
      (_) => unawaited(_killClaude()),
    );
    await _killClaude();
    final last = _autoRestartedAt;
    final now = DateTime.now();
    if (state.cutOff != null &&
        (last == null || now.difference(last) > autoRestartWindow)) {
      _autoRestartedAt = now;
      unawaited(
        globalState.safeRun(ref.read(coreActionProvider.notifier).restartCore),
      );
    }
  }

  Future<void> _killClaude() async {
    if (state.cutOff == null) return;
    try {
      final killed = await (await _controller).adapter.killClaudeApps();
      final known = state.cutOff;
      if (known == null || killed.every(known.contains)) return;
      state = state.copyWith(cutOff: {...known, ...killed}.toList());
    } catch (error) {
      commonPrint.log(
        'Killing Claude failed: ${compactError(error)}',
        logLevel: LogLevel.error,
      );
    }
  }

  void _endCutOff() {
    _cutOffTimer?.cancel();
    _cutOffTimer = null;
    if (state.cutOff != null) state = state.copyWith(cutOff: null);
  }

  void restartProxy() {
    if (_running) return;
    ref.read(commonActionProvider.notifier).toggleRunning();
  }

  Future<void> setEnabled(bool value) async {
    await _savePrefs(state.prefs.copyWith(enabled: value));
    if (state.prefs.enabled != value) return;
    _lastAutoSyncedKey = null;
    _syncObserveTimer();
    if (!value) {
      _endCutOff();
      _restoreTimer?.cancel();
      if (state.hasPendingRestore && !ref.read(safeModeProvider)) {
        await restore(cause: GuardRestoreCause.guardOff);
      }
      return;
    }
    if (!ref.read(guardNetworkChecksProvider).ipv6Off) disableIpv6();
    if (_running) await refreshObservation();
  }

  void disableIpv6() => ref
      .read(patchClashConfigProvider.notifier)
      .update(
        (config) => config.copyWith(
          ipv6: false,
          generalOverrideKeys: {
            ...config.generalOverrideKeys,
            GeneralOverrideKey.ipv6,
          },
        ),
      );

  void enableTun() => ref
      .read(patchClashConfigProvider.notifier)
      .update((config) => config.copyWith.tun(enable: true));

  Future<void> setChromeLanguageMode(ChromeLanguageMode mode) =>
      _savePrefs(state.prefs.copyWith(chromeLanguageMode: mode));

  Future<void> setHomeTimezone(String zone) => _run(() async {
    final controller = await _controller;
    if (!await controller.adapter.hasTimezone(zone)) {
      throw MessageException(currentAppLocalizations.macEnvInvalid(zone));
    }
    final prefs = state.prefs.copyWith(homeTimezone: zone);
    await controller.savePrefs(prefs);
    state = state.copyWith(prefs: prefs);
  }, notice: () => currentAppLocalizations.done);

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

  static bool _domestic(String? countryCode) =>
      countryCode?.toUpperCase() == 'CN';

  /// Only the exit an AI service reports counts, and only abroad: a mainland
  /// address is the direct connection, which the system must not follow.
  Future<void> _resolveActiveExitProfile({bool autoMatch = true}) async {
    final id = ++_geoId;
    final traces = state.observation?.traces;
    final trace = _running
        ? [traces?[AiTraceTarget.claude], traces?[AiTraceTarget.chatgpt]]
              .whereType<AiExitTraceResult>()
              .where((trace) => trace.ok && !_domestic(trace.countryCode))
              .firstOrNull
        : null;
    if (trace == null) {
      state = state.copyWith(
        detectedExitProfile: null,
        resolvingExitGeo: false,
      );
      return;
    }
    final ip = trace.ip!;
    state = state.copyWith(
      resolvingExitGeo: true,
      detectedExitProfile: state.detectedExitProfile?.exitIp == ip
          ? state.detectedExitProfile
          : null,
    );
    final located = await ref
        .read(exitIpGeoResolverProvider)
        .resolve(
          ip: ip,
          fallbackCountryCode: trace.countryCode,
          proxyRunning: true,
          mixedPort: ref.read(patchClashConfigProvider).mixedPort,
          source: trace.target.label,
        );
    if (!ref.mounted || id != _geoId) return;
    final profile = _domestic(located?.countryCode) ? null : located;
    state = state.copyWith(
      detectedExitProfile: profile,
      resolvingExitGeo: false,
    );
    if (!autoMatch ||
        profile == null ||
        !state.prefs.enabled ||
        ref.read(safeModeProvider) ||
        state.busy ||
        _asking) {
      return;
    }
    final key =
        '${profile.countryCode}|${profile.timezone}|${profile.language}';
    if (_lastAutoSyncedKey == key) return;
    final snapshot = await (await _controller).current();
    if (!ref.mounted || id != _geoId || state.busy || _asking) return;
    state = state.copyWith(snapshot: snapshot);
    if (snapshot.matches(profile)) return;
    _lastAutoSyncedKey = key;
    unawaited(_askThenApply(profile, snapshot));
  }

  /// The guard never changes the system unasked. A refusal holds for this
  /// exit until the proxy restarts or the switch is flipped; an answer that
  /// comes after either is dropped.
  Future<void> _askThenApply(
    EnvironmentProfile exit,
    EnvironmentSnapshot now,
  ) async {
    _asking = true;
    try {
      final agreed = await ref
          .read(guardPromptsProvider)
          .confirmChange(
            exit,
            guardChangeTo(now, exit),
            home: state.prefs.homeTimezone ?? now.currentTimezone,
          );
      if (!agreed || !ref.mounted || !state.prefs.enabled || !_running) return;
      if (state.busy) {
        _lastAutoSyncedKey = null;
        return;
      }
      await applyProfile(exit);
    } finally {
      _asking = false;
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
