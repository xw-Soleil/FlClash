import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_alerts.dart';
import 'package:fl_clash/features/mac_environment/guard_notifications.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:prism_ui/banner.dart';

const _normal = GuardNetworkChecks(
  tun: true,
  ipv6Off: true,
  guarded: true,
  systemProxy: true,
  aiExit: 'private node',
);

MacEnvironmentState _sample(String? ip, {String? chat, int latency = 50}) =>
    MacEnvironmentState(
      observation: AiExitObservation(
        checkedAt: DateTime(2026),
        proxyRunning: true,
        mixedPort: 7890,
        traces: {
          for (final (target, value) in [
            (AiTraceTarget.claude, ip),
            (AiTraceTarget.chatgpt, chat),
          ])
            target: AiExitTraceResult(
              target: target,
              stage: value == null ? AiTraceStage.timeout : AiTraceStage.ok,
              ip: value,
              latencyMs: latency,
            ),
        },
        routeSample: const AiRouteSample(),
      ),
    );

class _Guard extends MacEnvironmentNotifier {
  @override
  MacEnvironmentState build() => const MacEnvironmentState();
  void observe(MacEnvironmentState next) =>
      state = next.copyWith(prefs: state.prefs);
}

class _Notifications extends Fake implements GuardNotifications {
  int requests = 0;
  bool allow = false;
  final messages = <String>[];

  @override
  Future<bool> requestPermission() async {
    requests++;
    return allow;
  }

  @override
  Future<bool> post(String title, String body) async {
    messages.add(body);
    return true;
  }
}

class _Prefs extends Fake implements MacEnvironmentController {
  EnvironmentGuardPrefs? persisted;
  @override
  Future<void> savePrefs(EnvironmentGuardPrefs value) async {
    persisted = EnvironmentGuardPrefs.fromJson(value.toJson());
  }
}

void main() {
  final s = currentAppLocalizations;
  late GuardAlertMonitor monitor;
  setUp(() => monitor = GuardAlertMonitor());
  void update(
    MacEnvironmentState state, {
    GuardNetworkChecks network = _normal,
    bool running = true,
    int? index,
    AiChain? chain,
  }) {
    monitor.update(
      state: state,
      network: network,
      running: running,
      activeIndex: index,
      chain: chain,
    );
  }

  test(
    'compares successful service IPs independently across failed and empty reads',
    () {
      update(_sample('192.0.2.1', chat: '192.0.2.5'));
      update(_sample(null));
      update(const MacEnvironmentState());
      update(_sample('192.0.2.1', latency: 101));
      expect(monitor.take(), isNull);
      update(_sample('192.0.2.2', chat: '192.0.2.6'));
      final alert = monitor.take()!;
      expect(alert.level, BannerLevel.warning);
      expect(alert.text, contains('Claude'));
      expect(alert.text, contains('ChatGPT'));
      expect(alert.text, isNot(contains('192.0.2.')));
      update(_sample('192.0.2.2', chat: '192.0.2.6'));
      expect(monitor.take(), isNull);
    },
  );

  test(
    'guard and core stops clear old probes and ignore changes when inactive',
    () {
      const off = GuardNetworkChecks(tun: false, ipv6Off: false);
      update(_sample('192.0.2.1'));
      update(const MacEnvironmentState(), running: false);
      expect(monitor.take()?.text, s.macEnvCoreStopped);
      update(_sample('192.0.2.2'));
      expect(monitor.take()?.text, isNot(contains(s.macEnvExitIpChanged)));
      update(_sample('192.0.2.3'), network: off);
      update(_sample('192.0.2.4'), network: off);
      expect(monitor.take()?.text, contains(s.disabled));
      update(_sample('192.0.2.5'), network: off);
      expect(monitor.take(), isNull);
      update(_sample('192.0.2.6'));
      expect(monitor.take()?.text, contains(s.enabled));
    },
  );

  test(
    'distinguishes identically named hops and blocked, checking and ready',
    () {
      AiChainRef node(int id) => AiChainRef(
        profileId: id,
        name: 'private node',
        fingerprint: 'a' * 64,
      );
      final chain = AiChain(fronts: [node(1), node(2)], exit: node(3));
      void report({int? index, bool pending = false, bool lost = false}) {
        update(
          const MacEnvironmentState(),
          chain: chain,
          index: index,
          network: GuardNetworkChecks(
            tun: true,
            ipv6Off: true,
            guarded: true,
            aiChain: true,
            aiExitPending: pending,
            aiChainTunMissing: lost,
            aiExit: index == null ? null : chain.exit.name,
          ),
        );
      }

      report(index: 0);
      report(pending: true);
      expect(monitor.take(), isNull);
      report(index: 1);
      expect(monitor.take()?.text, s.macEnvFrontChanged);
      report();
      expect(monitor.take()?.text, s.aiChainBlocked);
      report(lost: true);
      expect(monitor.take()?.level, BannerLevel.error);
      report(index: 1);
      expect(monitor.take()?.text, s.macEnvExitReady);
      report(index: 1);
      expect(monitor.take(), isNull);
      update(const MacEnvironmentState());
      final text = monitor.take()!.text;
      expect(text, contains(s.macEnvExitChanged));
      expect(text, isNot(contains('private node')));
    },
  );

  test(
    'first observed direct connection is urgent and an empty sample cannot clear it',
    () {
      const unsafe = MacEnvironmentState(
        liveSample: AiRouteSample(sampled: true, directCount: 1),
      );
      const safe = MacEnvironmentState(
        liveSample: AiRouteSample(sampled: true, proxyCount: 1),
      );
      update(unsafe);
      expect(monitor.take()?.level, BannerLevel.error);
      update(
        const MacEnvironmentState(liveSample: AiRouteSample(sampled: true)),
      );
      update(
        const MacEnvironmentState(liveSample: AiRouteSample(error: 'no data')),
      );
      update(unsafe);
      expect(monitor.take(), isNull);
      update(safe);
      expect(monitor.take()?.text, s.macEnvNoDirectSample);
      update(unsafe);
      update(safe);
      final alert = monitor.take()!;
      expect(alert.level, BannerLevel.error);
      expect(alert.text, contains(s.macEnvDirectDetected));
    },
  );

  test(
    'DNS, language, proxy and TUN changes merge without disclosing raw values',
    () {
      MacEnvironmentState state(bool changed) => MacEnvironmentState(
        dnsPath: MacDnsPath(
          core: (
            device: 'utun1',
            tun: true,
            ipv6Off: true,
            resolvers: ['198.18.0.2'],
          ),
          routes: {'198.18.0.2': changed ? 'en0' : 'utun1'},
        ),
        snapshot: EnvironmentSnapshot(EnvironmentJournal(), {
          'timezone': changed ? 'Europe/London' : 'America/Chicago',
          'languages': ['en-US'],
        }, {}),
        proxies: MacProxyObservation(confirmed: changed ? ['secret app'] : []),
        browserCheck: BrowserCheck(
          acceptLanguage: 'en',
          languages: [changed ? 'en-GB' : 'en-US'],
          timezone: 'UTC',
          chrome: true,
        ),
      );
      update(state(false));
      update(const MacEnvironmentState());
      expect(monitor.take(), isNull);
      update(
        state(true),
        network: const GuardNetworkChecks(
          guarded: true,
          tun: false,
          ipv6Off: false,
          aiExit: 'private node',
        ),
      );
      final alert = monitor.take()!;
      expect(alert.level, BannerLevel.error);
      for (final label in [
        'TUN',
        'IPv6',
        s.systemProxy,
        s.macEnvDnsUnverified,
        s.macEnvConflictReview,
        s.macEnvSystemChanged,
        s.macEnvBrowserChanged,
      ]) {
        expect(alert.text, contains(label));
      }
      for (final raw in [
        'secret app',
        '198.18.0.2',
        'London',
        'en-GB',
        'private node',
      ]) {
        expect(alert.text, isNot(contains(raw)));
      }
    },
  );

  testWidgets(
    'background delivery needs permission and respects opt-out and disposal',
    (tester) async {
      final notifications = _Notifications();
      final prefs = _Prefs();
      final guard = _Guard();
      final container = ProviderContainer(
        overrides: [
          safeModeProvider.overrideWithValue(false),
          runTimeProvider.overrideWithBuild((_, _) => 1),
          currentProfileProvider.overrideWith((_) => null),
          macEnvironmentProvider.overrideWith(() => guard),
          guardNetworkChecksProvider.overrideWithValue(_normal),
          guardNotificationsProvider.overrideWithValue(notifications),
          macEnvironmentControllerProvider.overrideWith((_) async => prefs),
        ],
      );
      container.read(aiGuardAlertsProvider);
      guard.observe(_sample('192.0.2.1'));
      guard.observe(_sample('192.0.2.2'));
      await tester.pump(const Duration(seconds: 1));
      expect(notifications.requests, 0);
      expect(notifications.messages, isEmpty);
      await guard.setBackgroundAlerts(true);
      expect(prefs.persisted, isNull);
      notifications.allow = true;
      await guard.setBackgroundAlerts(true);
      expect(prefs.persisted?.backgroundAlerts, isTrue);
      guard.observe(_sample('192.0.2.3'));
      guard.observe(_sample('192.0.2.4'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(notifications.messages, isEmpty);
      await tester.pump(const Duration(milliseconds: 200));
      expect(notifications.messages.single, contains('Claude'));
      expect(notifications.messages.single, isNot(contains('192.0.2')));
      guard.observe(_sample('192.0.2.5'));
      await guard.setBackgroundAlerts(false);
      expect(prefs.persisted?.backgroundAlerts, isFalse);
      await tester.pump(const Duration(seconds: 1));
      expect(notifications.messages, hasLength(1));
      expect(notifications.requests, 2);
      await guard.setBackgroundAlerts(true);
      guard.observe(_sample('192.0.2.6'));
      container.dispose();
      await tester.pump(const Duration(seconds: 1));
      expect(notifications.messages, hasLength(1));
    },
  );
}
