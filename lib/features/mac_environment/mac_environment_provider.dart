import 'dart:async';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_chain_controller.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_exit.dart';
import 'package:fl_clash/features/mac_environment/ai_stop_guard.dart';
import 'package:fl_clash/features/mac_environment/guard_notifications.dart';
import 'package:fl_clash/features/mac_environment/exit_ip_geo.dart';
import 'package:fl_clash/features/mac_environment/mac_diagnostics_service.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/features/mac_environment/mac_service.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_stop_dialog.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

final macEnvironmentControllerProvider =
    FutureProvider<MacEnvironmentController>((ref) async {
      final adapter = ProcessMacSettingsAdapter(
        readOnly: ref.watch(safeModeProvider),
        readManagedLanguages: () => const MethodChannel(
          'com.follow.clash/managedPreferences',
        ).invokeListMethod<String>('chromeLanguages'),
        applyWithService: MacEnvironmentService.tryApply,
      );
      return MacEnvironmentController(await appPath.homeDirPath, adapter);
    });

final browserLanguageVerifierProvider = Provider((ref) {
  final verifier = BrowserLanguageVerifier();
  ref.onDispose(verifier.cancel);
  return verifier;
});
final guardNotificationsProvider = Provider((_) => const GuardNotifications());
final guardPlatformSupportedProvider = Provider((_) => system.isMacOS);
final aiExitObserverProvider = Provider((_) => AiExitObserver());
final aiStopGuardProvider = Provider<AiStopGuard?>((ref) {
  if (!system.isMacOS) return null;
  return AiStopGuard(
    readProcesses: () async {
      final controller = await ref.read(
        macEnvironmentControllerProvider.future,
      );
      return controller.adapter.detectAiProcesses();
    },
    readConnections: () => ref
        .read(coreHandlerProvider)
        .getConnectionsWith((connections) => connections),
    prompt: (risk) async {
      await windowPort?.show();
      return showAiStopDialog(risk);
    },
  );
});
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
  final groups = guarded ? ref.watch(groupsProvider) : const <Group>[];
  final chain = guarded ? ref.watch(aiChainProvider) : null;
  final exit = chain == null
      ? aiGuardExitOf(groups)
      : ref.watch(aiChainActiveIndexProvider) == null
      ? null
      : chain.exit.name;
  final report = chain == null ? null : ref.watch(aiChainReportProvider);
  final pending = chain == null
      ? groups.getGroup(aiGuardGroupName)?.now != 'REJECT'
      : report!.isLoading || report.value?.id != chain.id;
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
    tun: tun,
    ipv6Off: ipv6Off,
    systemProxy: ref.watch(
      networkSettingProvider.select((setting) => setting.systemProxy),
    ),
    guarded: guarded,
    aiChain: chain != null,
    aiChainUnavailable: !pending && report?.value?.now == 'UNAVAILABLE',
    aiChainTunMissing: !pending && report?.value?.now == 'NO_TUN',
    aiExit: exit,
    aiExitPending: guarded && exit == null && pending,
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
    this.dnsPath,
    this.results = const [],
    this.busy = false,
    this.notice,
    this.error,
    this.report,
    this.prefs = const EnvironmentGuardPrefs(),
    this.observation,
    this.liveSample,
    this.observing = false,
    this.detectedExitProfile,
    this.resolvingExitGeo = false,
    this.diagnostics,
    this.diagnosing = false,
    this.aiProcesses = const [],
    this.proxies = const MacProxyObservation(available: false),
    this.chromeLanguages = const {},
    this.browserCheck,
    this.checkingBrowser = false,
    this.cutOff,
  });
  final EnvironmentSnapshot? snapshot;
  final List<String> services;
  final List<String> profiles;
  final String? selectedService;
  final String? profile;
  final List<String>? dns;
  final MacDnsPath? dnsPath;
  final List<DnsProbeResult> results;
  final bool busy;
  final String? notice;
  final String? error;
  final EnvironmentRecoveryReport? report;
  final EnvironmentGuardPrefs prefs;
  final AiExitObservation? observation;
  final AiRouteSample? liveSample;
  AiRouteSample? get routeSample => liveSample ?? observation?.routeSample;
  final bool observing;
  final EnvironmentProfile? detectedExitProfile;
  final bool resolvingExitGeo;
  final MacDiagnosticReport? diagnostics;
  final bool diagnosing;
  final List<MacProcess> aiProcesses;
  List<String> get runningAiApps =>
      aiProcesses.map((m) => m.label).toSet().toList();
  final MacProxyObservation proxies;

  /// The first language each Chrome profile sets for itself; a profile that
  /// sets none follows the system and is left out.
  final Map<String, String> chromeLanguages;
  final BrowserCheck? browserCheck;
  final bool checkingBrowser;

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
    Object? dnsPath = _keep,
    List<DnsProbeResult>? results,
    bool? busy,
    Object? notice = _keep,
    Object? error = _keep,
    EnvironmentRecoveryReport? report,
    EnvironmentGuardPrefs? prefs,
    Object? observation = _keep,
    AiRouteSample? liveSample,
    bool? observing,
    Object? detectedExitProfile = _keep,
    bool? resolvingExitGeo,
    Object? diagnostics = _keep,
    bool? diagnosing,
    List<MacProcess>? aiProcesses,
    MacProxyObservation? proxies,
    Map<String, String>? chromeLanguages,
    Object? browserCheck = _keep,
    bool? checkingBrowser,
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
    dnsPath: identical(dnsPath, _keep) ? this.dnsPath : dnsPath as MacDnsPath?,
    results: results ?? this.results,
    busy: busy ?? this.busy,
    notice: identical(notice, _keep) ? this.notice : notice as String?,
    error: identical(error, _keep) ? this.error : error as String?,
    report: report ?? this.report,
    prefs: prefs ?? this.prefs,
    observation: identical(observation, _keep)
        ? this.observation
        : observation as AiExitObservation?,
    liveSample:
        liveSample ?? (identical(observation, _keep) ? this.liveSample : null),
    observing: observing ?? this.observing,
    detectedExitProfile: identical(detectedExitProfile, _keep)
        ? this.detectedExitProfile
        : detectedExitProfile as EnvironmentProfile?,
    resolvingExitGeo: resolvingExitGeo ?? this.resolvingExitGeo,
    diagnostics: identical(diagnostics, _keep)
        ? this.diagnostics
        : diagnostics as MacDiagnosticReport?,
    diagnosing: diagnosing ?? this.diagnosing,
    aiProcesses: aiProcesses ?? this.aiProcesses,
    proxies: proxies ?? this.proxies,
    chromeLanguages: chromeLanguages ?? this.chromeLanguages,
    browserCheck: identical(browserCheck, _keep)
        ? this.browserCheck
        : browserCheck as BrowserCheck?,
    checkingBrowser: checkingBrowser ?? this.checkingBrowser,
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
  int _appScanId = 0;
  bool _sampling = false;
  int _proxyScanId = 0;
  int _geoId = 0;
  int _browserId = 0;
  bool _browserAttempted = false;
  bool _automaticCheck = false;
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
  var _pendingInterruption = false;
  MacEnvironmentController? _guardSession;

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
    ref.listen(appVisibleProvider, (_, visible) {
      if (visible) _showInterruption();
    });
    ref.listen(aiChainActiveIndexProvider, (previous, next) {
      if (!_running || previous == next || _exiting) return;
      _resetObservation(resetBaseline: false, resetBrowser: false);
      if (next != null || ref.read(aiChainProvider) == null) {
        unawaited(refreshObservation());
      }
    });
    ref.listen(runTimeProvider.select((value) => value != null), (
      previous,
      running,
    ) {
      _syncObserveTimer();
      if (running) {
        _endCutOff();
        _restoreTimer?.cancel();
        if (state.prefs.enabled) {
          unawaited(refreshObservation());
        } else if (state.prefs.autoVerifyBrowser) {
          unawaited(_verifyManualEnvironment());
        }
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
          _resetObservation(resetBaseline: false, resetBrowser: false);
          unawaited(refreshObservation());
        }
      },
    );
    return const MacEnvironmentState();
  }

  void _invalidateBrowser() {
    _browserId++;
    _browserAttempted = false;
    if (state.checkingBrowser) {
      ref.read(browserLanguageVerifierProvider).cancel();
    }
    if (state.checkingBrowser || state.browserCheck != null) {
      state = state.copyWith(browserCheck: null, checkingBrowser: false);
    }
  }

  void _resetObservation({
    bool resetBaseline = true,
    bool resetBrowser = true,
  }) {
    if (resetBrowser) _invalidateBrowser();
    _observationId++;
    _proxyScanId++;
    _geoId++;
    if (resetBaseline) ref.read(aiExitObserverProvider).resetBaseline();
    state = state.copyWith(
      observing: false,
      observation: null,
      dnsPath: null,
      proxies: const MacProxyObservation(available: false),
      resolvingExitGeo: false,
      detectedExitProfile: null,
    );
  }

  Future<MacEnvironmentController> get _controller =>
      ref.read(macEnvironmentControllerProvider.future);

  Future<void> _load({String? service}) async {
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
    List<String>? dns;
    if (selected != null) {
      try {
        dns = (await adapter.read('dns:$selected') as List).cast<String>();
      } catch (error) {
        errors.add(error.toString());
      }
    }
    Future<List<MacProcess>> scan(
      Future<List<MacProcess>> Function() detect,
    ) async {
      try {
        return await detect();
      } catch (error) {
        errors.add(error.toString());
        return [];
      }
    }

    _appScanId++;
    final (prefs, apps) = await (
      controller.readPrefs(),
      scan(adapter.detectAiProcesses),
    ).wait;
    _syncOutboundWatch(prefs.enabled);
    _publishActive(prefs);
    _compareBrowserSettings(snapshot);
    if (_browserAttempted &&
        (state.profiles.isEmpty != profiles.isEmpty ||
            state.profile !=
                (profiles.contains(prefs.chromeProfile)
                    ? prefs.chromeProfile
                    : null) ||
            state.prefs.chromeLanguageMode != prefs.chromeLanguageMode ||
            !mapEquals(state.chromeLanguages, chromeLanguages))) {
      _invalidateBrowser();
    }
    state = state.copyWith(
      prefs: prefs,
      aiProcesses: apps,
      chromeLanguages: chromeLanguages,
      results: const <DnsProbeResult>[],
      snapshot: snapshot,
      services: services,
      profiles: profiles,
      selectedService: selected,
      dns: dns,
      profile: profiles.contains(prefs.chromeProfile)
          ? prefs.chromeProfile
          : null,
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
    if (state.prefs.enabled) {
      await refreshObservation();
    } else if (state.prefs.autoVerifyBrowser) {
      await _verifyIfReady(_browserProfile);
    }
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
    if (_exiting ||
        !state.busy && state.snapshot != null && !state.hasPendingRestore) {
      return;
    }
    // The running flag and the journal can both lag the stop notification.
    _restoreTimer = Timer(restoreDelay, () async {
      if (state.busy) return _scheduleRestore();
      final stop = _restoreTimer;
      if (state.snapshot == null &&
          state.prefs.enabled &&
          !_running &&
          !ref.read(safeModeProvider)) {
        await _run(_load);
      }
      if (!ref.mounted || stop != _restoreTimer || !_restoreOwed) return;
      await restore(cause: GuardRestoreCause.proxyStopped);
      if (!ref.mounted || stop != _restoreTimer || !_restoreOwed) return;
      final error = state.error;
      if (error != null &&
          await ref.read(guardPromptsProvider).retryRestore(error) &&
          ref.mounted &&
          stop == _restoreTimer &&
          _restoreOwed) {
        await restore(cause: GuardRestoreCause.proxyStopped);
      }
    });
  }

  void _syncObserveTimer() {
    final want = !_exiting && state.prefs.enabled && _running;
    if (want == (_observeTimer != null)) return;
    unawaited(_guardSession?.setGuardRunning(want));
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
        (state.hasPendingRestore || state.busy || state.snapshot == null) &&
        !ref.read(safeModeProvider);
    _exiting = true;
    _invalidateBrowser();
    _observeTimer?.cancel();
    _restoreTimer?.cancel();
    _endCutOff();
    await _guardSession?.setGuardRunning(false);
    if (owed) await (await _controller).restoreOnExit();
  }

  Future<void> refresh() async {
    await _run(_load);
    await refreshObservation();
  }

  Future<void> recheckAiExit({bool reload = false}) async {
    if (state.busy) return;
    if (_running && ref.read(aiGuardActiveProvider)) {
      await _run(ref.read(proxiesActionProvider.notifier).updateGroups);
      if (!ref.mounted) return;
    }
    ref.read(environmentVerificationProvider).refresh();
    await (reload ? refresh() : refreshObservation());
  }

  Future<void> selectService(String service) =>
      _run(() => _load(service: service));
  Future<void> selectProfile(String? profile) => _run(() async {
    if (profile != null && !state.profiles.contains(profile)) {
      throw MessageException(currentAppLocalizations.macEnvInvalid(profile));
    }
    await (await _controller).savePrefs(
      state.prefs.copyWith(chromeProfile: profile),
    );
    _invalidateBrowser();
    _lastAutoSyncedKey = null;
    await _load();
  });

  Future<void> applyRegion(EnvironmentRegion region) =>
      applyProfile(EnvironmentProfile.fromRegion(region));

  Future<void> applyProfile(EnvironmentProfile profile) async {
    if (state.busy) return;
    await _run(
      () async {
        _invalidateBrowser();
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
    if (ref.mounted && state.error == null) await _verifyIfReady(profile);
  }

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
        try {
          await (await _controller).restore(exactKey: exactKey);
        } finally {
          _resetObservation();
        }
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

  void _compareBrowserSettings(EnvironmentSnapshot snapshot) {
    if (!_browserAttempted) return;
    final old = state.snapshot;
    final profile = state.profile;
    final key = 'chrome:$profile';
    if (old?.currentTimezone != snapshot.currentTimezone ||
        old?.currentLanguage != snapshot.currentLanguage ||
        old?.chromeManaged != snapshot.chromeManaged ||
        !listEquals(
          old?.values['chromePolicy'] as List?,
          snapshot.values['chromePolicy'] as List?,
        ) ||
        (profile != null &&
            snapshot.values.containsKey(key) &&
            old?.values.containsKey(key) == true &&
            old?.values[key] != snapshot.values[key])) {
      _invalidateBrowser();
    }
  }

  Future<void> setBackgroundAlerts(bool value) async {
    if (ref.read(safeModeProvider) || state.prefs.backgroundAlerts == value) {
      return;
    }
    await _run(() async {
      if (value &&
          !await ref.read(guardNotificationsProvider).requestPermission()) {
        if (ref.mounted) {
          dialogs.showBanner(currentAppLocalizations.macEnvAlertsDenied);
        }
        return;
      }
      if (!ref.mounted || ref.read(safeModeProvider)) return;
      final prefs = state.prefs.copyWith(backgroundAlerts: value);
      await (await _controller).savePrefs(prefs);
      if (ref.mounted) state = state.copyWith(prefs: prefs);
    });
  }

  Future<void> setAutoVerifyBrowser(bool value) async {
    if (state.busy || ref.read(safeModeProvider)) return;
    await _savePrefs(state.prefs.copyWith(autoVerifyBrowser: value));
    if (!ref.mounted || state.prefs.autoVerifyBrowser != value) return;
    if (!value) {
      if (_automaticCheck && state.checkingBrowser) _invalidateBrowser();
      return;
    }
    if (state.browserCheck == null && !state.checkingBrowser) {
      _browserAttempted = false;
    }
    await _verifyIfReady(
      state.prefs.enabled
          ? state.detectedExitProfile
          : _browserProfile ?? state.detectedExitProfile,
    );
  }

  Future<void> _verifyManualEnvironment() async {
    if (!_running || state.busy || ref.read(safeModeProvider)) return;
    await _run(_load);
    if (ref.mounted && state.error == null && !state.prefs.enabled) {
      await _verifyIfReady(_browserProfile);
    }
  }

  Future<void> _verifyIfReady(EnvironmentProfile? profile) async {
    if (profile == null ||
        _exiting ||
        !_running ||
        state.busy ||
        !state.prefs.autoVerifyBrowser ||
        _browserAttempted ||
        ref.read(safeModeProvider) ||
        state.cutOff != null ||
        state.snapshot?.matchesEditableSettings(
              profile,
              mode: state.prefs.chromeLanguageMode,
              chromeProfile: state.profile,
            ) !=
            true) {
      return;
    }
    try {
      await _openBrowser(automatic: true, target: profile);
    } catch (error) {
      if (ref.mounted) state = state.copyWith(error: error.toString());
    }
  }

  Future<void> openBrowser() => _run(() => _openBrowser(automatic: false));

  Future<void> _openBrowser({
    required bool automatic,
    EnvironmentProfile? target,
  }) async {
    _automaticCheck = automatic;
    _browserAttempted = true;
    final id = ++_browserId;
    state = state.copyWith(checkingBrowser: true, browserCheck: null);
    try {
      await ref
          .read(browserLanguageVerifierProvider)
          .open(
            state.snapshot?.targetRegion,
            profile: target ?? state.detectedExitProfile ?? _browserProfile,
            background: automatic,
            chromeProfile: state.profile,
            preferChrome: state.profiles.isNotEmpty,
            onResult: (check) {
              if (!ref.mounted || id != _browserId) return;
              state = state.copyWith(
                checkingBrowser: false,
                browserCheck: check,
                error: check == null
                    ? currentAppLocalizations.timeout
                    : state.error,
              );
            },
          );
    } catch (_) {
      if (ref.mounted && id == _browserId) {
        state = state.copyWith(checkingBrowser: false);
        rethrow;
      }
    }
  }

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
        ref.read(guardPlatformSupportedProvider) &&
        prefs.enabled &&
        !ref.read(safeModeProvider);
  }

  void _showInterruption() {
    if (!_pendingInterruption || _exiting || !ref.read(appVisibleProvider)) {
      return;
    }
    _pendingInterruption = false;
    ref.read(guardPromptsProvider).interrupted();
  }

  /// Reads the switch before the proxy first starts, so a launch that starts
  /// it runs the guard's rules and TUN from the first connection.
  Future<void> preloadPrefs() async {
    try {
      final controller = await _controller;
      final prefs = await controller.readPrefs();
      if (!ref.mounted || _exiting) return;
      _publishActive(prefs);
      state = state.copyWith(prefs: prefs);
      if (_guardSession != null || ref.read(safeModeProvider)) return;
      _guardSession = controller;
      final prior = controller.setGuardRunning(false);
      if (_observeTimer != null && prefs.enabled && _running) {
        unawaited(controller.setGuardRunning(true));
      } else {
        _syncObserveTimer();
      }
      _pendingInterruption = await prior;
      if (!ref.mounted || _exiting) return;
      _showInterruption();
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
        ref.read(aiChainProvider) != null ||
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

  Future<void> changeAiExit(int profileId, String proxyName) async {
    bool active() =>
        ref.mounted &&
        !_exiting &&
        _running &&
        !ref.read(safeModeProvider) &&
        ref.read(aiGuardActiveProvider) &&
        ref.read(aiChainProvider) == null &&
        ref.read(currentProfileProvider)?.id == profileId;
    if (state.busy || !active()) return;
    final group = ref.read(groupsProvider).getGroup(aiGuardGroupName);
    if (group == null ||
        group.type != GroupType.Selector ||
        group.now == proxyName ||
        !group.all.any(
          (item) =>
              item.name == proxyName &&
              (proxyName == 'REJECT' || isAiExitNode(item)),
        )) {
      return;
    }
    final proxies = ref.read(proxiesActionProvider.notifier);
    await _run(() async {
      _resetObservation(resetBrowser: false);
      await proxies.changeProxy(
        groupName: aiGuardGroupName,
        proxyName: proxyName,
      );
      if (active()) await proxies.updateGroups();
    });
    if (!active()) return;
    // Only the Core's selection can confirm the switch. A profile pick is optimistic.
    final selected = ref.read(groupsProvider).getGroup(aiGuardGroupName)?.now;
    if (selected != proxyName) {
      state = state.copyWith(error: currentAppLocalizations.macEnvExitPending);
    }
    ref.read(environmentVerificationProvider).refresh();
    await refreshObservation();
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
    if (!value &&
        state.prefs.enabled &&
        ref.read(aiChainProvider) != null &&
        !await ref.read(systemActionProvider.notifier).allowUserStop()) {
      return;
    }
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

  Future<void> setChromeLanguageMode(ChromeLanguageMode mode) async {
    await _savePrefs(state.prefs.copyWith(chromeLanguageMode: mode));
    if (state.prefs.chromeLanguageMode == mode) {
      _invalidateBrowser();
      _lastAutoSyncedKey = null;
    }
  }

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

  Future<void> refreshTraffic({required bool scanApps}) async {
    if (_sampling || _exiting || state.busy || state.observing) return;
    final running = _running && state.cutOff == null;
    if (!running && !scanApps) return;
    final id = _observationId;
    final scanId = _appScanId;
    _sampling = true;
    try {
      final sample = await ref
          .read(aiExitObserverProvider)
          .sampleAiConnections(
            proxyRunning: running,
            readConnections: _connections,
          );
      if (!ref.mounted || _exiting || id != _observationId) return;
      List<MacProcess>? apps;
      String? scanError;
      if (scanApps) {
        try {
          apps = await (await _controller).adapter.detectAiProcesses();
        } catch (error) {
          apps = const [];
          scanError = error.toString();
        }
      }
      if (!ref.mounted ||
          _exiting ||
          id != _observationId ||
          scanId != _appScanId ||
          running != (_running && state.cutOff == null)) {
        return;
      }
      state = state.copyWith(
        liveSample: sample,
        aiProcesses: apps,
        error: scanError ?? state.error,
      );
    } catch (error) {
      if (ref.mounted &&
          !_exiting &&
          id == _observationId &&
          scanId == _appScanId) {
        state = state.copyWith(
          liveSample: AiRouteSample(error: error.toString()),
        );
      }
    } finally {
      _sampling = false;
    }
  }

  Future<void> refreshObservation() async {
    if (state.observing) return;
    final id = ++_observationId;
    state = state.copyWith(observing: true, dnsPath: null);
    try {
      final (result, path, _) = await (
        ref
            .read(aiExitObserverProvider)
            .observe(
              proxyRunning: _running,
              mixedPort: ref.read(patchClashConfigProvider).mixedPort,
              readConnections: _connections,
            ),
        _readDnsPath(),
        _scanProxies(),
      ).wait;
      if (ref.mounted && id == _observationId) {
        state = state.copyWith(observation: result, dnsPath: path);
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
    final mode = state.prefs.chromeLanguageMode;
    final picked = mode == ChromeLanguageMode.profile ? state.profile : null;
    final key =
        '${profile.countryCode}|${profile.timezone}|${profile.language}|${profile.exitIp}|$mode|$picked';
    final snapshot = await (await _controller).current(chromeProfile: picked);
    if (!ref.mounted ||
        id != _geoId ||
        state.busy ||
        _asking ||
        !state.prefs.enabled ||
        mode != state.prefs.chromeLanguageMode ||
        (mode == ChromeLanguageMode.profile && picked != state.profile)) {
      return;
    }
    _compareBrowserSettings(snapshot);
    state = state.copyWith(snapshot: snapshot);
    if (snapshot.matchesEditableSettings(
      profile,
      mode: mode,
      chromeProfile: picked,
    )) {
      await _verifyIfReady(profile);
      return;
    }
    if (_lastAutoSyncedKey == key) return;
    _lastAutoSyncedKey = key;
    unawaited(_askThenApply(profile, snapshot, id, key));
  }

  /// The guard never changes the system unasked. A refusal holds for this
  /// exit until the proxy restarts or the switch is flipped; an answer that
  /// comes after either is dropped.
  Future<void> _askThenApply(
    EnvironmentProfile exit,
    EnvironmentSnapshot now,
    int id,
    String key,
  ) async {
    _asking = true;
    try {
      final strings = currentAppLocalizations;
      final agreed = await ref
          .read(guardPromptsProvider)
          .confirmChange(
            exit,
            guardChangeTo(now, exit),
            home: state.prefs.homeTimezone ?? now.currentTimezone,
            detail: now.chromeManaged
                ? (strings.macEnvChromeLanguage, strings.macEnvChromeManaged)
                : state.prefs.chromeLanguageMode == ChromeLanguageMode.policy
                ? (strings.macEnvChromeMode, strings.macEnvChromePolicy)
                : state.profile == null
                ? null
                : (strings.macEnvProfile, state.profile!),
          );
      if (!ref.mounted ||
          _exiting ||
          !state.prefs.enabled ||
          !_running ||
          ref.read(safeModeProvider) ||
          _lastAutoSyncedKey != key) {
        return;
      }
      if (state.busy || id != _geoId || state.detectedExitProfile != exit) {
        _lastAutoSyncedKey = null;
        return;
      }
      if (!agreed) return;
      await applyProfile(exit);
      if (ref.mounted && state.error != null) _lastAutoSyncedKey = null;
    } finally {
      _asking = false;
    }
  }

  Future<MacDnsPath> _readDnsPath() async {
    try {
      final running = _running;
      final core = ref.read(coreHandlerProvider);
      final adapter = (await _controller).adapter;
      return await observeMacDnsPath(
        adapter,
        readCore: running ? core.networkSnapshot : null,
      );
    } catch (_) {
      return const MacDnsPath();
    }
  }

  Future<void> runDiagnostics() async {
    if (state.diagnosing) return;
    state = state.copyWith(diagnosing: true);
    try {
      final controller = await _controller;
      final config = ref.read(patchClashConfigProvider);
      final observationId = _observationId;
      final scanId = ++_proxyScanId;
      final path = await _readDnsPath();
      if (!ref.mounted) return;
      final report = await ref
          .read(macDiagnosticsServiceProvider)
          .run(
            proxyRunning: ref.read(runTimeProvider) != null,
            mixedPort: config.mixedPort,
            dnsPath: path,
            readQueries: () => ref.read(dnsQueriesProvider).list,
            systemProxyEnabled: ref.read(networkSettingProvider).systemProxy,
            adapter: controller.adapter,
            readSnapshot: controller.current,
            activeExitProfile: state.detectedExitProfile,
            browserCheck: state.browserCheck,
            readConnections: _connections,
          );
      if (ref.mounted && observationId == _observationId) {
        state = state.copyWith(
          diagnostics: report,
          dnsPath: path,
          proxies: scanId == _proxyScanId ? report.proxies : null,
        );
      }
    } catch (error) {
      if (ref.mounted) state = state.copyWith(error: error.toString());
    } finally {
      if (ref.mounted) state = state.copyWith(diagnosing: false);
    }
  }

  Future<void> _scanProxies() async {
    final id = ++_proxyScanId;
    var proxies = const MacProxyObservation(available: false);
    try {
      proxies = await (await _controller).adapter.observeProxies();
    } catch (_) {}
    if (ref.mounted && id == _proxyScanId) {
      state = state.copyWith(proxies: proxies);
    }
  }

  Future<void> _readProcesses() async {
    _appScanId++;
    final adapter = (await _controller).adapter;
    try {
      final (apps, _) = await (
        adapter.detectAiProcesses(),
        _scanProxies(),
      ).wait;
      state = state.copyWith(aiProcesses: apps);
    } catch (_) {
      state = state.copyWith(aiProcesses: const []);
      rethrow;
    }
  }

  Future<void> scanProcesses() => _run(_readProcesses);

  Future<void> revealProcess(MacProcess process) => _run(() async {
    await (await _controller).adapter.revealProcess(process);
  });

  Future<void> forceQuitProcess(MacProcess process) => _run(() async {
    final strings = currentAppLocalizations;
    if (!process.canQuit || ref.read(safeModeProvider)) {
      throw MessageException(strings.macEnvProcessProtected);
    }
    if (!state.aiProcesses.contains(process) &&
        !state.proxies.processes.contains(process)) {
      throw MessageException(strings.macEnvProcessChanged);
    }
    _appScanId++;
    try {
      await (await _controller).adapter.forceQuitProcess(process);
      if (state.proxies.processes.contains(process)) {
        state = state.copyWith(diagnostics: null);
      }
      if (process.label == 'Google Chrome') {
        _invalidateBrowser();
        _browserAttempted = true;
      }
    } finally {
      await _readProcesses();
    }
  }, notice: () => currentAppLocalizations.done);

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
      if (!await ref.read(systemActionProvider.notifier).allowUserStop()) {
        return;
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
