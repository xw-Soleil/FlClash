import 'dart:async';
import 'dart:convert';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_exit_observer.dart';
import 'package:fl_clash/features/mac_environment/browser_language_verifier.dart';
import 'package:fl_clash/features/mac_environment/exit_ip_geo.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/providers/service_status.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _Core extends Fake implements CoreHandlerInterface {
  @override
  Future<R> getConnectionsWith<R>(
    R Function(List<TrackerInfo>) present,
  ) async => present([]);
}

class _Prompts extends GuardPrompts {
  var agree = true;
  var interruptions = 0;

  @override
  void interrupted() => interruptions++;

  Completer<bool>? hold;
  final asked = <(EnvironmentProfile, GuardChange)>[];
  final homes = <String?>[];
  final restoreErrors = <String>[];
  final retry = Completer<bool>();
  @override
  Future<bool> retryRestore(String error) {
    restoreErrors.add(error);
    return retry.future;
  }

  final restores = <(GuardRestoreCause, GuardChange, List<String>)>[];
  @override
  Future<bool> confirmChange(
    EnvironmentProfile exit,
    GuardChange change, {
    String? home,
    (String, String)? detail,
  }) {
    asked.add((exit, change));
    homes.add(home);
    return hold?.future ?? Future.value(agree);
  }

  @override
  Future<void> restored(
    GuardRestoreCause cause,
    GuardChange change,
    List<String> apps,
  ) async => restores.add((cause, change, apps));
}

class _Setup extends SetupAction {
  bool stopped = false;
  bool succeed = true;
  bool? wants = false;
  @override
  void build() {}
  @override
  bool get wantsRunning => wants ?? super.wantsRunning;
  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    expect(running, false);
    stopped = true;
    return succeed;
  }
}

class _CoreAction extends CoreAction {
  var restarts = 0;
  @override
  void build() {}
  @override
  Future<bool> restartCore() async {
    restarts++;
    return true;
  }
}

class _Proxies extends ProxiesAction {
  final picks = <(String, String)>[];
  @override
  void build() {}
  @override
  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async => picks.add((groupName, proxyName));
}

class _Ips extends OutboundIpProbe {
  _Ips([this.initial = const IpInfo(ip: '192.0.2.20', countryCode: 'GB')]);
  final IpInfo? initial;
  final tracked = <String>{};
  final refreshed = <String>[];
  @override
  RoutedProbeState<String, IpInfo> build() => _value(initial);
  RoutedProbeState<String, IpInfo> _value(IpInfo? ip) => RoutedProbeState({
    routedOutbound: ProbeEntry(phase: ProbePhase.fresh, value: ip),
  });
  void publish(IpInfo? ip) => state = _value(ip);
  @override
  void watch(String target) => tracked.add(target);
  @override
  void unwatch(String target) => tracked.remove(target);
  @override
  void refresh(Iterable<String> targets) => refreshed.addAll(targets);
}

class _Verifier extends BrowserLanguageVerifier {
  EnvironmentProfile? opened;
  final launches = <bool>[];
  void Function(BrowserCheck?)? finish;
  @override
  Future<void> open(
    EnvironmentRegion? region, {
    EnvironmentProfile? profile,
    String? chromeProfile,
    bool preferChrome = false,
    bool background = false,
    void Function(BrowserCheck?)? onResult,
  }) async {
    opened = profile;
    launches.add(background);
    finish = onResult;
  }
}

class _Services extends ServiceStatus {
  final tracked = <ServiceTarget>{};
  final refreshed = <ServiceTarget>[];
  @override
  RoutedProbeState<ServiceTarget, ServiceCheck> build() =>
      const RoutedProbeState({
        ServiceTarget.gemini: ProbeEntry(
          phase: ProbePhase.fresh,
          value: ServiceCheck(ServiceProbeStatus.restricted),
        ),
      });
  @override
  void watch(ServiceTarget target) => tracked.add(target);
  @override
  void unwatch(ServiceTarget target) => tracked.remove(target);
  @override
  void refresh(Iterable<ServiceTarget> targets) => refreshed.addAll(targets);
}

void main() {
  late Fixture f;
  late ProviderContainer container;
  late _Setup setup;
  late _CoreAction core;
  late _Proxies proxies;
  late MacEnvironmentNotifier actions;
  late AiExitObserver observer;
  late _Ips ips;
  late _Verifier verifier;
  late _Prompts prompts;
  late Map<AiTraceTarget, String> traces;
  late GeoRequest requestGeo;
  var safeMode = false;
  late List<Uri> opened;
  MacEnvironmentState state() => container.read(macEnvironmentProvider);
  ProviderContainer launch({bool safe = false, AiExitObserver? exits}) {
    final scoped = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(safe),
        outboundIpProbeProvider.overrideWith(() => _Ips(null)),
        exitIpGeoResolverProvider.overrideWithValue(
          ExitIpGeoResolver(
            request: (url, port, timeout) => requestGeo(url, port, timeout),
          ),
        ),
        macEnvironmentControllerProvider.overrideWith(
          (_) async => f.controller,
        ),
        setupActionProvider.overrideWith(_Setup.new),
        guardPromptsProvider.overrideWithValue(prompts),
        aiExitObserverProvider.overrideWithValue(exits ?? observer),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
      ],
    );
    addTearDown(scoped.dispose);
    scoped.listen(patchClashConfigProvider, (_, _) {});
    return scoped;
  }

  Future<void> until(bool Function(MacEnvironmentState) predicate) async {
    if (predicate(state())) return;
    final ready = Completer<void>();
    final sub = container.listen(macEnvironmentProvider, (_, next) {
      if (!ready.isCompleted && predicate(next)) ready.complete();
    });
    try {
      await ready.future.timeout(const Duration(seconds: 5));
    } finally {
      sub.close();
    }
  }

  Future<void> eventually(bool Function() done) async {
    final limit = DateTime.now().add(const Duration(seconds: 5));
    while (!done()) {
      if (DateTime.now().isAfter(limit)) fail('timed out');
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
  }

  Future<void> idle() => Future<void>.delayed(const Duration(milliseconds: 40));

  setUp(() {
    f = Fixture();
    setup = _Setup();
    core = _CoreAction();
    proxies = _Proxies();
    opened = [];
    safeMode = false;
    ips = _Ips(null);
    verifier = _Verifier();
    prompts = _Prompts();
    traces = {for (final t in AiTraceTarget.values) t: 'ip=192.0.2.4\nloc=US'};
    requestGeo = (url, _, _) async {
      final seoul = url.pathSegments.last == '192.0.2.10';
      return (
        status: 200,
        body: jsonEncode({
          'location': {
            'country_code': seoul ? 'KR' : 'US',
            'timezone': seoul ? 'Asia/Seoul' : 'America/New_York',
            'city': seoul ? 'Seoul' : 'New York',
          },
        }),
      );
    };
    observer = AiExitObserver(
      request: (target, _, _) async =>
          (status: 200, body: traces[target] ?? ''),
    );
    container = ProviderContainer(
      overrides: [
        guardPlatformSupportedProvider.overrideWithValue(true),
        safeModeProvider.overrideWith((_) => safeMode),
        outboundIpProbeProvider.overrideWith(() => ips),
        browserLanguageVerifierProvider.overrideWithValue(verifier),
        exitIpGeoResolverProvider.overrideWithValue(
          ExitIpGeoResolver(
            request: (url, port, timeout) => requestGeo(url, port, timeout),
          ),
        ),
        macEnvironmentControllerProvider.overrideWith(
          (_) async => f.controller,
        ),
        setupActionProvider.overrideWith(() => setup),
        coreActionProvider.overrideWith(() => core),
        proxiesActionProvider.overrideWith(() => proxies),
        guardPromptsProvider.overrideWithValue(prompts),
        aiExitObserverProvider.overrideWithValue(observer),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
        cleanIpUrlOpenerProvider.overrideWithValue(
          (uri) async => opened.add(uri),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(networkSettingProvider, (_, _) {});
    container.listen(patchClashConfigProvider, (_, _) {});
    actions = container.read(macEnvironmentProvider.notifier);
  });

  test('only normal launches consume an interrupted guard run once', () async {
    await f.controller.setGuardRunning(true);
    final safe = launch(safe: true).read(macEnvironmentProvider.notifier);
    await safe.preloadPrefs();
    await safe.restoreOnExit();
    expect(prompts.interruptions, 0);
    expect(f.guardMarker.existsSync(), isTrue);
    await actions.preloadPrefs();
    await actions.preloadPrefs();
    expect(prompts.interruptions, 1);
    expect(f.guardMarker.existsSync(), isFalse);
    await launch().read(macEnvironmentProvider.notifier).preloadPrefs();
    expect(prompts.interruptions, 1);
  });

  test('silent launch waits for the first visible window to warn', () async {
    await f.controller.setGuardRunning(true);
    final visible = container.read(appVisibleProvider.notifier);
    visible.shown = false;
    await actions.preloadPrefs();
    expect(prompts.interruptions, 0);
    visible.shown = true;
    expect(prompts.interruptions, 1);
    visible.shown = false;
    visible.shown = true;
    expect(prompts.interruptions, 1);
  });

  test('guard marker follows runtime and is cleared on clean exit', () async {
    await f.controller.savePrefs(const EnvironmentGuardPrefs(enabled: true));
    await actions.preloadPrefs();
    expect(f.guardMarker.existsSync(), isFalse);
    prompts.agree = false;
    final runtime = container.read(runTimeProvider.notifier);
    runtime.value = 1;
    await eventually(() => f.guardMarker.existsSync());
    await actions.preloadPrefs();
    expect(prompts.interruptions, 0);
    runtime.value = null;
    await eventually(() => !f.guardMarker.existsSync());
    runtime.value = 2;
    await actions.restoreOnExit();
    expect(f.guardMarker.existsSync(), isFalse);
    await launch().read(macEnvironmentProvider.notifier).preloadPrefs();
    expect(prompts.interruptions, 0);
  });

  test('running without protection leaves no guard marker', () async {
    await actions.preloadPrefs();
    container.read(runTimeProvider.notifier).value = 1;
    expect(await f.controller.setGuardRunning(false), isFalse);
  });

  test(
    'browser checks are opt-in, reused for a new IP, and reset on stop',
    () async {
      final run = container.read(runTimeProvider.notifier);
      run.value = 1;
      await actions.refresh();
      await actions.syncToExitIp();
      await idle();
      expect(verifier.launches, isEmpty);
      await actions.setEnabled(true);
      await actions.setAutoVerifyBrowser(true);
      expect((await f.controller.readPrefs()).autoVerifyBrowser, isTrue);
      expect(verifier.launches, [true]);
      expect(state().browserCheck, isNull);
      const result = BrowserCheck(
        acceptLanguage: 'en-US',
        languages: ['en-US', 'en'],
        timezone: 'America/New_York',
        chrome: true,
      );
      verifier.finish!(result);
      for (final target in AiTraceTarget.values) {
        traces[target] = 'ip=192.0.2.5\nloc=US';
      }
      await actions.refresh();
      expect(state().detectedExitProfile?.exitIp, '192.0.2.5');
      expect(state().browserCheck, same(result));
      expect(verifier.launches, [true]);
      await actions.openBrowser();
      expect(verifier.launches, [true, false]);
      run.value = null;
      verifier.finish!(result);
      expect(state().browserCheck, isNull);
      expect(state().checkingBrowser, isFalse);
    },
  );

  test(
    'automatic verification waits for consent, never loops on timeout, and follows settings',
    () async {
      prompts.hold = Completer<bool>();
      await actions.setAutoVerifyBrowser(true);
      await actions.setEnabled(true);
      container.read(runTimeProvider.notifier).value = 1;
      await eventually(() => prompts.asked.isNotEmpty);
      expect(verifier.launches, isEmpty);
      prompts.hold!.complete(true);
      await eventually(() => verifier.launches.isNotEmpty);
      verifier.finish!(null);
      await idle();
      await actions.refresh();
      expect(state().browserCheck, isNull);
      expect(verifier.launches, [true]);
      for (final t in AiTraceTarget.values) {
        traces[t] = 'ip=192.0.2.10\nloc=KR';
      }
      await actions.refreshObservation();
      await eventually(() => verifier.launches.length == 2);
      expect(verifier.opened?.timezone, 'Asia/Seoul');
      await actions.setAutoVerifyBrowser(false);
      expect(state().checkingBrowser, isFalse);
      expect((await f.controller.readPrefs()).autoVerifyBrowser, isFalse);
      await actions.refresh();
      expect(verifier.launches, [true, true]);
    },
  );

  test(
    'manual sync resolves an exit, prioritizes successful traces and verifies the applied city',
    () async {
      await expectLater(
        actions.syncToExitIp(),
        throwsA(isA<MessageException>()),
      );
      container.read(runTimeProvider.notifier).value = 1;
      ips.publish(const IpInfo(ip: '192.0.2.10', countryCode: 'KR'));
      await actions.refresh();
      final first = state().detectedExitProfile!;
      expect(
        (first.source, first.exitIp, first.city),
        ('Claude', '192.0.2.4', 'New York'),
      );
      await actions.openBrowser();
      expect(verifier.opened, first);
      expect(f.mac.writes, isEmpty);
      await actions.syncToExitIp();
      expect(state().notice, contains('Claude'));
      expect(state().snapshot?.targetTimezone, 'America/New_York');
      expect(f.mac.values['locale'], 'en_US');
      traces.remove(AiTraceTarget.claude);
      await actions.refreshObservation();
      expect(state().detectedExitProfile?.source, 'ChatGPT');
      traces.clear();
      await actions.refreshObservation();
      expect(state().detectedExitProfile, isNull);
      await actions.openBrowser();
      expect(verifier.opened, first);
      traces = {AiTraceTarget.chatgpt: 'ip=192.0.2.10\nloc=KR'};
      await actions.refreshObservation();
      expect(state().detectedExitProfile?.timezone, 'Asia/Seoul');
      await actions.runDiagnostics();
      expect(
        state().diagnostics!.checks.last.detail,
        contains('exitTimezone: America/New_York ≠ Asia/Seoul'),
      );
    },
  );

  test(
    'a Chrome-only mismatch still asks for consent before writing',
    () async {
      f.mac.values.addAll({
        'timezone': 'America/New_York',
        'autoTimezone': false,
        'languages': ['en-US'],
        'locale': 'en_US',
      });
      final hold = prompts.hold = Completer();
      await actions.refresh();
      await actions.setEnabled(true);
      container.read(runTimeProvider.notifier).value = 1;
      await eventually(() => prompts.asked.isNotEmpty);
      expect(f.mac.writes, isEmpty);
      hold.complete(true);
      await until((s) => !s.busy && s.hasPendingRestore);
      expect(f.mac.writes, ['chromePolicy']);
      await actions.selectProfile('Default');
      expect((await f.controller.readPrefs()).chromeProfile, 'Default');
      await actions.selectProfile(null);
      expect((await f.controller.readPrefs()).chromeProfile, isNull);
    },
  );

  test(
    'approval for a previous exit expires even if the proxy stays up',
    () async {
      final hold = prompts.hold = Completer();
      await actions.refresh();
      await actions.setEnabled(true);
      container.read(runTimeProvider.notifier).value = 1;
      await eventually(() => prompts.asked.isNotEmpty);
      traces = {AiTraceTarget.claude: 'ip=192.0.2.10\nloc=KR'};
      await actions.refreshObservation();
      hold.complete(true);
      await idle();
      expect(state().detectedExitProfile?.timezone, 'Asia/Seoul');
      expect(f.mac.writes, isEmpty);
    },
  );

  test('a new AI exit is matched once and stopping clears the suppression '
      'key', () async {
    traces = {AiTraceTarget.claude: 'ip=192.0.2.8\nloc=US'};
    await actions.refresh();
    expect(ips.tracked, isEmpty);
    await actions.setEnabled(true);
    expect(ips.tracked, {routedOutbound});
    final runtime = container.read(runTimeProvider.notifier)..value = 1;
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    expect(state().detectedExitProfile?.source, 'Claude');
    final writes = f.mac.writes.length;
    f.mac.values['timezone'] = 'Etc/UTC';
    await actions.refresh();
    expect(f.mac.writes, hasLength(writes));
    traces = {AiTraceTarget.claude: 'ip=192.0.2.10\nloc=KR'};
    await actions.refreshObservation();
    await until((s) => !s.busy && s.snapshot?.currentTimezone == 'Asia/Seoul');
    expect(f.mac.writes.where((k) => k == 'timezone'), hasLength(2));
    expect(state().snapshot?.targetCountryCode, 'KR');
    runtime.value = null;
    expect(state().detectedExitProfile, isNull);
    f.mac.values['timezone'] = 'Etc/UTC';
    runtime.value = 2;
    await actions.refresh();
    await until((s) => !s.busy && s.snapshot?.currentTimezone == 'Asia/Seoul');
    expect(f.mac.writes.where((k) => k == 'timezone'), hasLength(3));
  });

  test('only an AI exit abroad counts: the general exit and a mainland AI '
      'exit are neither shown nor followed', () async {
    traces.clear();
    await actions.refresh();
    await actions.setEnabled(true);
    container.read(runTimeProvider.notifier).value = 1;
    ips.publish(const IpInfo(ip: '192.0.2.8', countryCode: 'US'));
    await until((s) => s.observation != null && !s.observing);
    await idle();
    expect(state().detectedExitProfile, isNull);

    traces = {AiTraceTarget.claude: 'ip=192.0.2.30\nloc=CN'};
    await actions.refreshObservation();
    await idle();
    expect(state().detectedExitProfile, isNull);

    final located = requestGeo;
    requestGeo = (url, _, _) async => (
      status: 200,
      body: jsonEncode({
        'location': {'country_code': 'CN', 'timezone': 'Asia/Shanghai'},
      }),
    );
    traces = {AiTraceTarget.claude: 'ip=192.0.2.31\nloc=US'};
    await actions.refreshObservation();
    await idle();
    expect(state().detectedExitProfile, isNull);
    expect(state().resolvingExitGeo, false);
    expect(prompts.asked, isEmpty);
    expect(f.mac.writes, isEmpty);

    requestGeo = located;
    traces = {
      AiTraceTarget.claude: 'ip=192.0.2.30\nloc=CN',
      AiTraceTarget.chatgpt: 'ip=192.0.2.8\nloc=US',
    };
    await actions.refreshObservation();
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    expect(prompts.asked.single.$1.source, 'ChatGPT');
  });

  test('the guard asks before it changes anything; a refusal holds for the '
      'exit until the proxy restarts', () async {
    traces = {AiTraceTarget.claude: 'ip=192.0.2.8\nloc=US'};
    prompts.agree = false;
    await actions.refresh();
    await actions.setEnabled(true);
    final runtime = container.read(runTimeProvider.notifier)..value = 1;
    await eventually(() => prompts.asked.isNotEmpty);
    final (exit, change) = prompts.asked.single;
    expect((exit.source, exit.exitIp), ('Claude', '192.0.2.8'));
    expect(prompts.homes.single, 'Europe/Paris');
    expect(change, (
      fromTimezone: 'Europe/Paris',
      toTimezone: 'America/New_York',
      fromLanguage: 'fr',
      toLanguage: 'en-US',
    ));
    expect(f.mac.writes, isNot(contains('timezone')));
    expect((await f.controller.readPrefs()).homeTimezone, isNull);
    await actions.refreshObservation();
    await idle();
    expect(prompts.asked, hasLength(1));

    prompts.agree = true;
    runtime.value = null;
    runtime.value = 2;
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    expect(prompts.asked, hasLength(2));
    expect(state().prefs.homeTimezone, 'Europe/Paris');
  });

  test('a Dubai exit matches once in English and restores on stop', () async {
    traces = {AiTraceTarget.claude: 'ip=192.0.2.9\nloc=AE'};
    requestGeo = (_, _, _) async => (
      status: 200,
      body:
          '{"location":{"country_code":"AE","timezone":"Asia/Dubai","city":"Dubai"}}',
    );
    final before = Map.of(f.mac.values);
    actions.restoreDelay = const Duration(milliseconds: 10);
    await actions.refresh();
    await actions.setEnabled(true);
    final runtime = container.read(runTimeProvider.notifier)..value = 1;
    await until((s) => !s.busy && s.snapshot?.currentTimezone == 'Asia/Dubai');
    final (exit, change) = prompts.asked.single;
    expect(exit.locale, 'en_AE');
    expect(change.toLanguage, 'en-US');
    expect(f.mac.values['languages'], ['en-US']);
    expect(f.mac.values['chromePolicy'], ['en-US', 'en']);
    expect(f.mac.values['locale'], 'en_AE');
    expect(state().snapshot?.originalAppLanguage, 'fr');
    await actions.refreshObservation();
    expect(prompts.asked, hasLength(1));
    runtime.value = null;
    await until((s) => !s.busy && !s.hasPendingRestore);
    expect(f.mac.values, before);
    expect(state().snapshot?.originalAppLanguage, isNull);
  });

  test('an answer that comes after the proxy stopped changes nothing; one '
      'question is open at a time', () async {
    traces = {AiTraceTarget.claude: 'ip=192.0.2.8\nloc=US'};
    final hold = prompts.hold = Completer();
    await actions.refresh();
    await actions.setEnabled(true);
    final runtime = container.read(runTimeProvider.notifier)..value = 1;
    await eventually(() => prompts.asked.isNotEmpty);
    traces = {AiTraceTarget.claude: 'ip=192.0.2.10\nloc=KR'};
    await actions.refreshObservation();
    await idle();
    expect(state().detectedExitProfile?.timezone, 'Asia/Seoul');
    expect(prompts.asked, hasLength(1));
    runtime.value = null;
    hold.complete(true);
    await idle();
    expect(f.mac.writes, isNot(contains('timezone')));
    expect(f.mac.values['timezone'], 'Europe/Paris');
  });

  test(
    'an older lookup cannot overwrite a newer exit or survive a stop',
    () async {
      final pending = <String, Completer<({int status, String body})>>{};
      requestGeo = (url, _, _) =>
          (pending[url.pathSegments.last] ??= Completer()).future;
      final runtime = container.read(runTimeProvider.notifier)..value = 1;
      Future<void> exitAt(String ip) async {
        traces = {AiTraceTarget.claude: 'ip=$ip\nloc=CA'};
        unawaited(actions.refreshObservation());
        await eventually(() => pending.containsKey(ip));
      }

      await exitAt('192.0.2.1');
      expect(state().resolvingExitGeo, true);
      await exitAt('192.0.2.2');
      const result = (
        status: 200,
        body: '{"location":{"timezone":"America/Toronto"}}',
      );
      pending['192.0.2.2']!.complete(result);
      await until((s) => !s.resolvingExitGeo);
      pending['192.0.2.1']!.complete(result);
      await idle();
      expect(state().detectedExitProfile?.exitIp, '192.0.2.2');
      await exitAt('192.0.2.3');
      runtime.value = null;
      pending['192.0.2.3']!.complete(result);
      await idle();
      expect(state().resolvingExitGeo, false);
      expect(state().detectedExitProfile, isNull);
    },
  );

  test(
    'a load keeps the language each Chrome profile sets for itself',
    () async {
      await actions.refresh();
      expect(state().chromeLanguages, isEmpty);

      f.mac.values['chrome:Default'] = 'zh-CN,zh,en';
      await actions.refresh();
      expect(state().chromeLanguages, {'Default': 'zh-CN'});

      f.mac.unreadable = 'chrome:Default';
      await actions.refresh();
      expect(state().chromeLanguages, isEmpty);
      expect(state().error, isNull);
    },
  );

  test('geo detection in safe mode never applies a profile', () async {
    safeMode = true;
    await actions.refresh();
    await actions.setEnabled(true);
    container.read(runTimeProvider.notifier).value = 1;
    await until((s) => s.detectedExitProfile != null);
    expect(state().detectedExitProfile?.timezone, 'America/New_York');
    await container.pump();
    expect(f.mac.writes, isEmpty);
  });

  test(
    'an exit arriving during another change waits for the next observation',
    () async {
      await actions.refresh();
      await actions.setEnabled(true);
      final entered = Completer<void>();
      final decision = Completer<RecoveryConfirmation>();
      final recovery = actions.forceRecoverAndDisconnect((_) {
        entered.complete();
        return decision.future;
      });
      await entered.future;
      container.read(runTimeProvider.notifier).value = 1;
      await until((s) => s.detectedExitProfile != null && !s.observing);
      expect(state().busy, true);
      decision.complete(const RecoveryConfirmation(confirmed: false));
      await recovery;
      expect(f.mac.writes, isEmpty);
      await actions.refreshObservation();
      await until(
        (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
      );
    },
  );

  test('the switch starts off, keeps the user network settings and puts the '
      'environment back when disabled', () async {
    GuardNetworkChecks checks() => container.read(guardNetworkChecksProvider);
    await actions.refresh();
    expect(state().prefs.enabled, false);
    expect((checks().tun, checks().ipv6Off), (false, false));
    expect(checks().systemProxy, true);
    container
        .read(networkSettingProvider.notifier)
        .update((setting) => setting.copyWith(systemProxy: false));
    expect(checks().systemProxy, false);
    container.read(runTimeProvider.notifier).value = 1;
    await actions.refreshObservation();
    expect(f.mac.writes, isEmpty);
    await actions.setEnabled(true);
    expect((checks().tun, checks().ipv6Off), (false, false));
    expect(container.read(patchClashConfigProvider).ipv6, false);
    actions.enableTun();
    expect(checks().tun, true);
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    expect((await f.controller.readPrefs()).enabled, true);
    await actions.setEnabled(false);
    expect(state().hasPendingRestore, false);
    expect(f.mac.values['timezone'], 'Europe/Paris');
    final (cause, change, _) = prompts.restores.single;
    expect(cause, GuardRestoreCause.guardOff);
    expect(change, (
      fromTimezone: 'America/New_York',
      toTimezone: 'Europe/Paris',
      fromLanguage: 'en-US',
      toLanguage: 'fr',
    ));
    expect((await f.controller.readPrefs()).homeTimezone, 'Europe/Paris');
    expect(ips.tracked, isEmpty);
    final writes = f.mac.writes.length;
    await actions.refreshObservation();
    await idle();
    expect(f.mac.writes, hasLength(writes));
  });

  test('a Core that dies under the guard gets Claude killed now and again '
      'until the proxy runs, and is restarted once per window', () async {
    actions
      ..cutOffInterval = const Duration(milliseconds: 5)
      ..autoRestartWindow = const Duration(minutes: 5);
    traces = {};
    f.mac.claudeRunning = [claudeDesktopLabel, claudeCodeLabel];
    await actions.refresh();
    await actions.onCoreCrashed();
    expect((state().cutOff, f.mac.claudeKills), (null, 0));
    await actions.setEnabled(true);
    expect(container.read(aiGuardActiveProvider), true);
    container.read(runTimeProvider.notifier).value = 1;
    await actions.onCoreCrashed();
    expect(state().cutOff, isNull, reason: 'no run was lost');
    setup.wants = true;
    container.read(runTimeProvider.notifier).value = null;
    await actions.onCoreCrashed();
    expect(state().cutOff, [claudeDesktopLabel, claudeCodeLabel]);
    expect(core.restarts, 1);
    await eventually(() => f.mac.claudeKills >= 3);
    await actions.onCoreCrashed();
    expect(core.restarts, 1);
    expect(f.mac.writes, isEmpty);
    expect(prompts.restores, isEmpty);
    container.read(runTimeProvider.notifier).value = 2;
    expect(state().cutOff, isNull);
    final kills = f.mac.claudeKills;
    await idle();
    expect(f.mac.claudeKills, kills);
    container.read(runTimeProvider.notifier).value = null;
    await actions.onCoreCrashed();
    expect(state().cutOff, isNotNull);
    await actions.setEnabled(false);
    expect(state().cutOff, isNull);
    expect(container.read(aiGuardActiveProvider), false);
  });

  test('the guard group starts on the pick of the profile AI group once, and '
      'never over a pick of its own', () async {
    final groups = [
      const Group(
        name: '🤖 AI 服务',
        type: GroupType.Selector,
        now: 'us-1',
        all: [Proxy(name: 'us-1', type: 'Socks5')],
      ),
      const Group(
        name: aiGuardGroupName,
        type: GroupType.Selector,
        now: 'REJECT',
        all: [
          Proxy(name: 'REJECT', type: 'Reject'),
          Proxy(name: 'us-1', type: 'Socks5'),
        ],
      ),
    ];
    var profile = const Profile(id: 7, autoUpdateDuration: Duration.zero);
    final scoped = ProviderContainer(
      overrides: [
        guardPlatformSupportedProvider.overrideWithValue(true),
        safeModeProvider.overrideWithValue(false),
        outboundIpProbeProvider.overrideWith(() => _Ips(null)),
        macEnvironmentControllerProvider.overrideWith(
          (_) async => f.controller,
        ),
        setupActionProvider.overrideWith(_Setup.new),
        proxiesActionProvider.overrideWith(() => proxies),
        currentProfileProvider.overrideWith((_) => profile),
        guardPromptsProvider.overrideWithValue(prompts),
        aiExitObserverProvider.overrideWithValue(observer),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(_Core())),
      ],
    );
    addTearDown(scoped.dispose);
    scoped.listen(patchClashConfigProvider, (_, _) {});
    final guard = scoped.read(macEnvironmentProvider.notifier);
    void publish(List<Group> next) =>
        scoped.read(groupsProvider.notifier).value = next;
    publish(groups);
    expect(proxies.picks, isEmpty, reason: 'the guard is off');
    await guard.refresh();
    await guard.setEnabled(true);
    publish([...groups]);
    expect(proxies.picks, [(aiGuardGroupName, 'us-1')]);
    publish([...groups]);
    expect(proxies.picks, hasLength(1));
    expect(scoped.read(guardNetworkChecksProvider).aiExit, isNull);
    publish([groups.first, groups.last.copyWith(now: 'us-1')]);
    expect(scoped.read(guardNetworkChecksProvider).aiExit, 'us-1');
    profile = profile.copyWith(
      id: 8,
      selectedMap: {aiGuardGroupName: 'REJECT'},
    );
    scoped.invalidate(currentProfileProvider);
    publish([...groups]);
    expect(proxies.picks, hasLength(1), reason: 'a pick of its own stays');
  });

  test('a restore goes to the pinned local zone, not to the zone another '
      'app had set before the guard changed it', () async {
    await actions.refresh();
    await actions.setHomeTimezone('Asia/Shanghai');
    expect((await f.controller.readPrefs()).homeTimezone, 'Asia/Shanghai');
    f.mac.values['timezone'] = 'America/Los_Angeles';
    await actions.setEnabled(true);
    container.read(runTimeProvider.notifier).value = 1;
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    expect(prompts.asked.single.$2.fromTimezone, 'America/Los_Angeles');
    expect(prompts.homes.single, 'Asia/Shanghai');
    await actions.setEnabled(false);
    expect(f.mac.values['timezone'], 'Asia/Shanghai');
    expect(prompts.restores.single.$2.toTimezone, 'Asia/Shanghai');
    expect(state().prefs.homeTimezone, 'Asia/Shanghai');

    f.mac.missingZones.add('Mars/Base');
    await actions.setHomeTimezone('Mars/Base');
    expect(state().error, contains('Mars/Base'));
    expect(state().prefs.homeTimezone, 'Asia/Shanghai');
  });

  test('start changes nothing: what an earlier run left applied stays, and '
      'what its exit prompt has since put back leaves the journal', () async {
    await f.controller.applyRegion(EnvironmentRegion.jp);
    await f.controller.savePrefs(const EnvironmentGuardPrefs(enabled: true));
    await actions.start();
    expect(state().prefs.enabled, true);
    expect(state().prefs.homeTimezone, 'Europe/Paris');
    expect(state().hasPendingRestore, true);
    expect(f.mac.values['timezone'], 'Asia/Tokyo');
    expect(f.mac.writes.where((key) => key == 'timezone'), hasLength(1));

    await actions.restoreOnExit();
    expect(f.mac.detached.single.keys, ['timezone', 'autoTimezone']);
    expect(f.journal.existsSync(), true);
    f.mac.values.addAll(f.mac.detached.single);
    final writes = f.mac.writes.length;
    final next = launch();
    await next.read(macEnvironmentProvider.notifier).start();
    expect(next.read(macEnvironmentProvider).hasPendingRestore, false);
    expect(f.journal.existsSync(), false);
    expect(f.mac.writes, hasLength(writes));
    expect(prompts.restores, isEmpty);
  });

  test(
    'stopping clears a pending journal when the dashboard already watches the running flag',
    () async {
      final runtime = container.read(runTimeProvider.notifier);
      actions.restoreDelay = const Duration(milliseconds: 15);
      await actions.refresh();
      await actions.setEnabled(true);
      prompts.agree = false;
      runtime.value = 1;
      container.listen(isStartProvider, (_, _) {}, fireImmediately: true);
      setup.wants = null;
      expect(container.read(setupActionProvider.notifier).wantsRunning, isTrue);
      await actions.applyRegion(EnvironmentRegion.us);
      expect(state().hasPendingRestore, isTrue);
      runtime.value = null;
      expect(setup.wantsRunning, isFalse);
      await until((s) => !s.busy && !s.hasPendingRestore);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      expect(f.mac.values['autoTimezone'], isTrue);
      expect(f.journal.existsSync(), isFalse);
    },
  );

  test(
    'a stop after preloading the guard reads the pending journal before the first snapshot',
    () async {
      await f.controller.savePrefs(const EnvironmentGuardPrefs(enabled: true));
      await f.controller.applyRegion(EnvironmentRegion.jp);
      await actions.preloadPrefs();
      prompts.agree = false;
      actions.restoreDelay = const Duration(milliseconds: 10);
      final runtime = container.read(runTimeProvider.notifier);
      runtime.value = 1;
      runtime.value = null;
      await eventually(() => prompts.restores.isNotEmpty);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      expect(f.journal.existsSync(), isFalse);
    },
  );

  test('local sampling leaves exit checks alone and clears on stop', () async {
    final runtime = container.read(runTimeProvider.notifier);
    runtime.value = 1;
    await actions.refreshTraffic(scanApps: true);
    expect(state().routeSample?.sampled, isTrue);
    expect(state().observation, isNull);
    expect(state().runningAiApps, ['Claude']);
    runtime.value = null;
    expect(state().routeSample, isNull);
    await actions.refreshTraffic(scanApps: true);
    expect(state().routeSample?.sampled, isFalse);
    expect(state().runningAiApps, ['Claude']);
  });

  test(
    'a stop while changing the first zone waits for the new journal',
    () async {
      final runtime = container.read(runTimeProvider.notifier);
      actions.restoreDelay = const Duration(milliseconds: 10);
      await actions.refresh();
      await actions.setEnabled(true);
      prompts.agree = false;
      runtime.value = 1;
      f.mac.onWrite = (key, value) {
        if (key == 'timezone' && value != 'Europe/Paris') {
          expect(state().busy, isTrue);
          expect(state().hasPendingRestore, isFalse);
          runtime.value = null;
        }
        return value;
      };
      await actions.applyRegion(EnvironmentRegion.jp);
      await until((s) => !s.busy && !s.hasPendingRestore);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      expect(f.mac.values['autoTimezone'], isTrue);
      expect(f.mac.values['languages'], ['fr', 'en']);
      expect(f.mac.values['locale'], 'fr_FR');
      expect(f.mac.values['chromePolicy'], isNull);
      expect(f.journal.existsSync(), isFalse);
    },
  );

  test(
    'cancelled authorization keeps only pending keys and offers a retry',
    () async {
      final runtime = container.read(runTimeProvider.notifier);
      actions.restoreDelay = const Duration(milliseconds: 10);
      await actions.refresh();
      await actions.setEnabled(true);
      prompts.agree = false;
      runtime.value = 1;
      await actions.applyRegion(EnvironmentRegion.us);
      await actions.configureDns('USB', '1.1.1.1');
      f.mac.onWrite = (key, value) {
        if (key == 'timezone') throw StateError('denied');
        return value;
      };
      runtime.value = null;
      await eventually(() => prompts.restoreErrors.isNotEmpty);
      expect(prompts.restoreErrors.single, contains('denied'));
      expect(state().hasPendingRestore, isTrue);
      expect(f.mac.values['languages'], ['fr', 'en']);
      expect(f.mac.values['chromePolicy'], isNull);
      expect(f.mac.values['dns:USB'], ['10.0.0.2']);
      f.mac.onWrite = null;
      prompts.retry.complete(true);
      await until((s) => !s.busy && !s.hasPendingRestore);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      expect(f.mac.values['autoTimezone'], isTrue);
      expect(state().error, isNull);
      expect(f.journal.existsSync(), isFalse);
    },
  );

  test(
    'exit queues behind an in-flight first write even without a UI snapshot of it',
    () async {
      await actions.refresh();
      await actions.setEnabled(true);
      late Future<void> exiting;
      f.mac.onWrite = (key, value) {
        if (key == 'timezone') exiting = actions.restoreOnExit();
        return value;
      };
      await actions.applyRegion(EnvironmentRegion.jp);
      await exiting;
      expect(f.mac.detached.single, {
        'timezone': 'Europe/Paris',
        'autoTimezone': true,
      });
      expect(f.mac.values['locale'], 'fr_FR');
    },
  );

  test('a stop puts the environment back after the delay; a restart inside it '
      'keeps the environment', () async {
    final runtime = container.read(runTimeProvider.notifier);
    actions.restoreDelay = const Duration(milliseconds: 40);
    await actions.refresh();
    await actions.setEnabled(true);
    runtime.value = 1;
    await until(
      (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
    );
    runtime.value = null;
    runtime.value = 2;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(f.mac.values['timezone'], 'America/New_York');
    setup.wants = true;
    runtime.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(f.mac.values['timezone'], 'America/New_York');
    setup.wants = false;
    runtime.value = 3;
    runtime.value = null;
    await until((s) => !s.busy && !s.hasPendingRestore);
    expect(f.mac.values['timezone'], 'Europe/Paris');
    expect(state().notice, isNull);
    final (cause, change, apps) = prompts.restores.single;
    expect(cause, GuardRestoreCause.proxyStopped);
    expect(change.toTimezone, 'Europe/Paris');
    expect(apps, ['Claude']);
  });

  test('while on and running, the exits are observed on a timer', () async {
    var requests = 0;
    final counted = launch(
      exits: AiExitObserver(
        request: (target, _, _) async {
          requests++;
          return (status: 200, body: '');
        },
      ),
    );
    final guard = counted.read(macEnvironmentProvider.notifier)
      ..observeInterval = const Duration(milliseconds: 30);
    final runtime = counted.read(runTimeProvider.notifier)..value = 1;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(requests, 0);
    await guard.setEnabled(true);
    final first = requests;
    expect(first, greaterThan(0));
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(requests, greaterThan(first));
    runtime.value = null;
    await Future<void>.delayed(const Duration(milliseconds: 60));
    final stopped = requests;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(requests, stopped);
  });

  test('exit with the switch off leaves a manual change alone', () async {
    await actions.applyRegion(EnvironmentRegion.jp);
    await actions.restoreOnExit();
    expect(f.mac.detached, isEmpty);
    expect(f.mac.values['locale'], 'en_JP');
    expect(state().hasPendingRestore, true);
  });

  test(
    'exit with the switch on puts the user settings back, hands the rest to a '
    'prompt and cancels the scheduled restore',
    () async {
      final runtime = container.read(runTimeProvider.notifier);
      actions.restoreDelay = const Duration(milliseconds: 20);
      await actions.start();
      await actions.setEnabled(true);
      runtime.value = 1;
      await until(
        (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
      );
      f.mac.batches.clear();
      await actions.restoreOnExit();
      expect(f.mac.values['locale'], 'fr_FR');
      expect(f.mac.values['timezone'], 'America/New_York');
      expect(f.mac.detached.single, {
        'timezone': 'Europe/Paris',
        'autoTimezone': true,
      });
      runtime.value = null;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(f.mac.batches, isEmpty);
    },
  );

  test(
    'loads service and profile choices, clears stale DNS probes and refreshes after writes',
    () async {
      await actions.refresh();
      expect(state().services, ['Wi-Fi', 'USB']);
      expect(state().selectedService, 'Wi-Fi');
      expect(state().dns, isEmpty);
      await actions.selectProfile('Default');
      await actions.setChromeLanguageMode(ChromeLanguageMode.profile);
      await actions.applyRegion(EnvironmentRegion.sg);
      expect(state().hasPendingRestore, true);
      expect(state().notice, isNotNull);
      expect(f.mac.values['chrome:Default'], 'en-US,en');
      await actions.selectService('USB');
      expect(state().dns, ['10.0.0.2']);
      await actions.configureDns('USB', '::1');
      await actions.testDns();
      expect(state().results.single.server, '::1');
      await actions.selectService('Wi-Fi');
      expect(state().results, isEmpty);
      await actions.restore(exactKey: 'dns:USB');
      expect(f.mac.values['dns:USB'], ['10.0.0.2']);
      await actions.selectProfile(null);
      expect(state().profile, isNull);
      await actions.restore();
      expect(state().hasPendingRestore, false);
      expect(state().busy, false);
    },
  );

  test(
    'preserves useful status on partial reads and propagates errors from mutations',
    () async {
      f.mac.unreadable = 'dns:Wi-Fi';
      await actions.refresh();
      expect(state().dns, isNull);
      expect(state().error, contains('dns:Wi-Fi'));
      await actions.testDns();
      expect(state().results, isEmpty);
      f.mac.servicesFail = true;
      f.mac.profilesFail = true;
      await actions.refresh();
      expect(state().selectedService, isNull);
      expect(state().error, contains('profiles'));
      expect(state().snapshot!.values['timezone'], 'Europe/Paris');
      f.mac.servicesFail = false;
      await actions.configureDns('Wi-Fi', 'bad');
      expect(state().error, contains('IPv4'));
      expect(state().busy, false);
      f.journal.writeAsStringSync('{');
      await actions.configureDns('Wi-Fi', '1.1.1.1');
      expect(state().error, contains('FormatException'));
      expect(f.mac.writes, isEmpty);
    },
  );

  test(
    'emergency recovery holds busy through confirmation, records independent failures and retries',
    () async {
      await actions.applyRegion(EnvironmentRegion.jp);
      setup.succeed = false;
      container
          .read(networkSettingProvider.notifier)
          .update((s) => s.copyWith(systemProxy: true));
      container
          .read(patchClashConfigProvider.notifier)
          .update((s) => s.copyWith.tun(enable: true));
      final decision = Completer<RecoveryConfirmation>();
      final entered = Completer<void>();
      final recovery = actions.forceRecoverAndDisconnect((apps) {
        expect(apps, ['Claude']);
        entered.complete();
        return decision.future;
      });
      await entered.future;
      expect(state().busy, true);
      await actions.applyRegion(EnvironmentRegion.de);
      expect(f.mac.values['timezone'], 'Asia/Tokyo');
      decision.complete(const RecoveryConfirmation(confirmed: false));
      expect(await recovery, isNull);
      expect(setup.stopped, false);
      f.mac.advisoryFails = true;
      f.mac.unreadable = 'locale';
      final report = await actions.forceRecoverAndDisconnect(
        (apps) async => RecoveryConfirmation(confirmed: apps.isEmpty),
      );
      expect(report!.ok, false);
      expect(report.steps.map((s) => s.error != null), [
        true,
        false,
        false,
        false,
        true,
      ]);
      expect(container.read(networkSettingProvider).systemProxy, false);
      expect(container.read(patchClashConfigProvider).tun.enable, false);
      expect(state().hasPendingRestore, true);
      f.mac.unreadable = null;
      setup.succeed = true;
      final retried = await actions.forceRecoverAndDisconnect(
        (_) async => const RecoveryConfirmation(confirmed: true),
      );
      expect(retried!.ok, true);
      expect(state().report, retried);
      expect(state().hasPendingRestore, false);
    },
  );

  test(
    'a running AI app never blocks a change; the notice says to reopen it',
    () async {
      await actions.refresh();
      expect(state().runningAiApps, ['Claude']);
      await actions.applyRegion(EnvironmentRegion.jp);
      expect(f.mac.values['chromePolicy'], ['en-US', 'en']);
      expect(state().notice, contains('Claude'));
      await actions.restore();
      expect(state().hasPendingRestore, false);
      expect(state().notice, isNull);
      final (cause, change, apps) = prompts.restores.single;
      expect(cause, GuardRestoreCause.manual);
      expect(change, (
        fromTimezone: 'Asia/Tokyo',
        toTimezone: 'Europe/Paris',
        fromLanguage: 'en-US',
        toLanguage: 'fr',
      ));
      expect(apps, ['Claude']);
      await actions.restore();
      expect(state().notice, contains('Restore successful'));
      expect(prompts.restores, hasLength(1));
      f.mac.advisoryFails = true;
      await actions.configureDns('Wi-Fi', '1.1.1.1');
      await actions.restore();
      expect(state().runningAiApps, isEmpty);
      expect(state().error, contains('ps'));
      expect(f.mac.values['dns:Wi-Fi'], isEmpty);
    },
  );

  test(
    'scans, opens the configured URL and publishes diagnostics independently of busy',
    () async {
      f.mac.conflicts = ['ClashX'];
      await actions.scanProcesses();
      expect(state().runningAiApps, ['Claude']);
      expect(state().proxies.conflicts, ['ClashX']);
      await actions.refresh();
      expect(state().observation!.proxyRunning, false);
      f.mac.conflicts = ['Surge'];
      await actions.refreshObservation();
      expect(state().proxies.conflicts, ['Surge']);
      f.mac.conflicts = ['ClashX'];
      final diagnostics = actions.runDiagnostics();
      expect(state().diagnosing, true);
      expect(state().busy, false);
      await actions.runDiagnostics();
      await diagnostics;
      expect(state().diagnostics!.conflictProcesses, ['ClashX']);
      expect(state().proxies.conflicts, ['ClashX']);
      expect(state().diagnosing, false);
      await actions.openCleanIpCheck();
      expect(opened.single.toString(), 'https://cleanip.io/claude');
      f.journal.writeAsStringSync('{');
      await actions.runDiagnostics();
      expect(
        state().diagnostics!.checks.last.detail,
        contains('FormatException'),
      );
      expect(state().diagnostics!.checks, hasLength(5));
      expect(state().diagnosing, false);
    },
  );

  test(
    'proxy transitions reset drift and restore only when enabled and idle',
    () async {
      final runtime = container.read(runTimeProvider.notifier);
      actions.restoreDelay = const Duration(milliseconds: 20);
      await actions.applyRegion(EnvironmentRegion.us);
      runtime.value = 1;
      final observation = actions.refreshObservation();
      expect(state().observing, true);
      expect(state().busy, false);
      await actions.refreshObservation();
      await observation;
      expect(state().observation!.routeSample.sampled, true);
      expect(
        state().observation!.traces.values.first.ipChange,
        ExitIpChange.first,
      );
      runtime.value = null;
      expect(state().observation, isNull);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(state().hasPendingRestore, true);
      await actions.setEnabled(true);
      runtime.value = 2;
      await until((s) => s.observation != null);
      expect(
        state().observation!.traces.values.first.ipChange,
        ExitIpChange.first,
      );
      await until(
        (s) => !s.busy && s.snapshot?.currentTimezone == 'America/New_York',
      );
      final entered = Completer<void>();
      final confirm = Completer<RecoveryConfirmation>();
      final decision = actions.forceRecoverAndDisconnect((_) {
        entered.complete();
        return confirm.future;
      });
      await entered.future;
      runtime.value = null;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(state().hasPendingRestore, true);
      confirm.complete(const RecoveryConfirmation(confirmed: false));
      await decision;
      await until((s) => !s.busy && !s.hasPendingRestore);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'optional termination and host proxy cleanup are recorded alongside recovery',
    () async {
      final report = await actions.forceRecoverAndDisconnect(
        (apps) async =>
            const RecoveryConfirmation(confirmed: true, terminateAiApps: true),
      );
      expect(report!.ok, true);
      expect(report.steps, hasLength(6));
      expect(f.mac.terminated, ['Claude']);
      expect(f.mac.cleared, ['Wi-Fi', 'USB']);
      expect(setup.stopped, true);
    },
  );

  test('safe mode blocks recovery before confirmation or host calls', () async {
    final safe = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(true),
        setupActionProvider.overrideWith(() => setup),
      ],
    );
    addTearDown(safe.dispose);
    await safe
        .read(macEnvironmentProvider.notifier)
        .forceRecoverAndDisconnect((_) async => fail('unexpected'));
    expect(safe.read(macEnvironmentProvider).error, contains('Safe mode'));
    expect(setup.stopped, false);
  });

  test(
    'failed app termination and network cleanup still allow journal restore',
    () async {
      await actions.applyRegion(EnvironmentRegion.de);
      f.mac.denyRecovery = true;
      final report = await actions.forceRecoverAndDisconnect(
        (_) async =>
            const RecoveryConfirmation(confirmed: true, terminateAiApps: true),
      );
      expect(report!.ok, false);
      expect(
        report.steps
            .where((step) => step.error != null)
            .map((step) => step.error),
        [contains('quit denied'), contains('proxy cleanup denied')],
      );
      expect(setup.stopped, true);
      expect(state().hasPendingRestore, false);
      expect(f.mac.values['timezone'], 'Europe/Paris');
    },
  );

  test(
    'safe mode never auto-restores a pending journal when the proxy stops',
    () async {
      await f.controller.applyRegion(EnvironmentRegion.de);
      await f.controller.savePrefs(const EnvironmentGuardPrefs(enabled: true));
      final safe = launch(safe: true);
      final guard = safe.read(macEnvironmentProvider.notifier)
        ..restoreDelay = Duration.zero;
      await guard.start();
      expect(safe.read(macEnvironmentProvider).prefs.enabled, true);
      final runtime = safe.read(runTimeProvider.notifier);
      runtime.value = 1;
      runtime.value = null;
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await guard.restoreOnExit();
      expect(f.mac.detached, isEmpty);
      expect(safe.read(macEnvironmentProvider).busy, false);
      expect(safe.read(macEnvironmentProvider).hasPendingRestore, true);
      expect(f.mac.values['timezone'], 'Europe/Berlin');
    },
  );

  test(
    'browser launch failure releases busy state and exposes the error',
    () async {
      final scoped = ProviderContainer(
        overrides: [
          browserLanguageVerifierProvider.overrideWithValue(
            BrowserLanguageVerifier(
              openBrowser: (_) async => throw StateError('launch failed'),
            ),
          ),
        ],
      );
      addTearDown(scoped.dispose);
      await scoped.read(macEnvironmentProvider.notifier).openBrowser();
      expect(scoped.read(macEnvironmentProvider).busy, false);
      expect(
        scoped.read(macEnvironmentProvider).error,
        contains('launch failed'),
      );
    },
  );

  test(
    'subscribes to routed IP and the three AI targets and releases every watcher',
    () async {
      final ips = _Ips();
      final services = _Services();
      final scoped = ProviderContainer(
        overrides: [
          outboundIpProbeProvider.overrideWith(() => ips),
          serviceStatusProvider.overrideWith(() => services),
        ],
      );
      addTearDown(scoped.dispose);
      final subscription = scoped.listen(
        environmentVerificationProvider,
        (_, _) {},
      );
      final result = subscription.read();
      expect(
        result.services[ServiceTarget.gemini]?.value?.status,
        ServiceProbeStatus.restricted,
      );
      expect(services.tracked, {
        ServiceTarget.claude,
        ServiceTarget.chatgpt,
        ServiceTarget.gemini,
      });
      expect(ips.tracked, {routedOutbound});
      result.refresh();
      expect(services.refreshed, unorderedEquals(services.tracked));
      expect(ips.refreshed, [routedOutbound]);
      subscription.close();
      await scoped.pump();
      expect(ips.tracked, isEmpty);
      expect(services.tracked, isEmpty);
    },
  );
}
