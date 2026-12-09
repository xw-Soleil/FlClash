import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_status_pill.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

class _Actions extends MacEnvironmentNotifier {
  final calls = <String>[];
  bool empty = false;
  bool directLeak = false;
  bool ipDrift = false;
  bool withConflicts = false;
  EnvironmentProfile? detectedProfile;
  bool resolvingGeo = false;
  final report = const EnvironmentRecoveryReport([
    EnvironmentRecoveryStep('Core', error: 'Stop failed'),
    EnvironmentRecoveryStep('TUN'),
  ]);

  @override
  MacEnvironmentState build() => empty
      ? const MacEnvironmentState(error: 'Read failed')
      : MacEnvironmentState(
          snapshot: EnvironmentSnapshot(
            EnvironmentJournal(
              original: {'dns:Wi-Fi': <String>[]},
              region: 'UK',
            ),
            {
              'timezone': 'Europe/London',
              'autoTimezone': false,
              'languages': ['en-GB'],
              'locale': 'en_GB',
            },
            {},
          ),
          services: ['Wi-Fi', 'USB'],
          selectedService: 'Wi-Fi',
          profiles: ['Default'],
          profile: 'Default',
          dns: ['::1'],
          results: const [
            DnsProbeResult('', [], error: 'DNS timeout'),
            DnsProbeResult('::1', ['192.0.2.2']),
          ],
          detectedExitProfile: detectedProfile,
          resolvingExitGeo: resolvingGeo,
          runningAiApps: const ['Claude', 'Google Chrome'],
          conflictProxyApps: withConflicts ? const ['Clash Verge'] : const [],
          observation: AiExitObservation(
            checkedAt: DateTime(2026, 12, 9, 10, 30, 5),
            proxyRunning: true,
            mixedPort: 7890,
            traces: {
              AiTraceTarget.claude: AiExitTraceResult(
                target: AiTraceTarget.claude,
                stage: AiTraceStage.ok,
                ip: '198.51.100.10',
                countryCode: 'GB',
                colo: 'LHR',
                latencyMs: 92,
                ipChange: ipDrift ? ExitIpChange.changed : ExitIpChange.same,
              ),
              AiTraceTarget.chatgpt: const AiExitTraceResult(
                target: AiTraceTarget.chatgpt,
                stage: AiTraceStage.ok,
                ip: '198.51.100.11',
                countryCode: 'GB',
                colo: 'LHR',
                latencyMs: 110,
                ipChange: ExitIpChange.first,
              ),
            },
            routeSample: AiRouteSample(
              sampled: true,
              proxyCount: 4,
              directCount: directLeak ? 1 : 0,
              rejectedCount: 1,
              directItems: directLeak
                  ? const [
                      AiDirectConnectionItem(
                        host: 'claude.ai',
                        process: 'Claude',
                        rule: 'MATCH',
                        chain: ['DIRECT'],
                      ),
                    ]
                  : const [],
            ),
          ),
        );

  @override
  Future<void> refresh() async => calls.add('refresh');
  @override
  Future<void> refreshObservation() async => calls.add('observe');
  @override
  Future<void> applyRegion(
    EnvironmentRegion region, {
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) async {
    if (state.prefs.stopGuardEnabled &&
        confirmStopGuard != null &&
        !await confirmStopGuard(state.runningAiApps)) {
      return;
    }
    calls.add(region.code);
  }

  @override
  Future<void> enableNetworkTime() async => calls.add('time');
  @override
  Future<void> restore({
    String? exactKey,
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) async => calls.add(exactKey ?? 'restore');
  @override
  Future<void> selectService(String service) async => calls.add(service);
  @override
  Future<void> selectProfile(String? profile) async =>
      calls.add(profile ?? 'none');
  @override
  Future<void> setChromeLanguageMode(ChromeLanguageMode mode) async {
    calls.add('mode:${mode.name}');
    state = state.copyWith(
      prefs: state.prefs.copyWith(chromeLanguageMode: mode),
    );
  }

  @override
  Future<void> syncToExitIp({
    Future<bool> Function(List<String>)? confirmStopGuard,
  }) async {
    if (state.prefs.stopGuardEnabled &&
        confirmStopGuard != null &&
        !await confirmStopGuard(state.runningAiApps)) {
      return;
    }
    calls.add('sync:${state.detectedExitProfile?.timezone}');
  }

  @override
  Future<void> setAutoMatchExitIp(bool value) async {
    calls.add('autoMatch:$value');
    state = state.copyWith(prefs: state.prefs.copyWith(autoMatchExitIp: value));
  }

  @override
  Future<void> setAutoRestoreOnStop(bool value) async {
    calls.add('auto:$value');
    state = state.copyWith(
      prefs: state.prefs.copyWith(autoRestoreOnStop: value),
    );
  }

  @override
  Future<void> setStopGuardEnabled(bool value) async {
    calls.add('guard:$value');
    state = state.copyWith(
      prefs: state.prefs.copyWith(stopGuardEnabled: value),
    );
  }

  @override
  Future<void> openBrowser() async => calls.add('browser');
  @override
  Future<void> openCleanIpCheck() async => calls.add('cleanip');
  @override
  Future<void> testDns() async => calls.add('probe');
  @override
  Future<void> scanProcesses() async => calls.add('scan');
  @override
  Future<void> configureDns(String service, String text) async =>
      calls.add('$service=$text');
  @override
  Future<void> runDiagnostics() async {
    calls.add('diag');
    state = state.copyWith(
      diagnostics: MacDiagnosticReport(
        startedAt: DateTime(2026, 12, 9, 10, 31, 0),
        durationMs: 245,
        checks: const [
          DiagnosticCheckItem(
            id: DiagnosticCheckId.corePorts,
            status: DiagnosticStatus.ok,
            summary: 'Local proxy reachable',
            detail: 'mixedPort=7890',
            durationMs: 12,
          ),
          DiagnosticCheckItem(
            id: DiagnosticCheckId.aiPaths,
            status: DiagnosticStatus.ok,
            summary: 'AI paths verified',
            durationMs: 120,
          ),
          DiagnosticCheckItem(
            id: DiagnosticCheckId.dns,
            status: DiagnosticStatus.warning,
            summary: 'DNS differs',
            durationMs: 45,
          ),
          DiagnosticCheckItem(
            id: DiagnosticCheckId.conflicts,
            status: DiagnosticStatus.ok,
            summary: 'No competing proxy detected',
            durationMs: 15,
          ),
          DiagnosticCheckItem(
            id: DiagnosticCheckId.systemEnv,
            status: DiagnosticStatus.error,
            summary: 'Environment mismatch',
            durationMs: 20,
          ),
        ],
        conflictProcesses: const [],
        findings: const ['DNS differs', 'Environment mismatch'],
        scrubbedText: 'scrubbed-diagnostic-report',
      ),
    );
  }

  @override
  Future<EnvironmentRecoveryReport?> forceRecoverAndDisconnect(
    Future<RecoveryConfirmation> Function(List<String>) confirm,
  ) async {
    final decision = await confirm(['Claude', 'Google Chrome']);
    if (!decision.confirmed) return null;
    calls.add('recover:${decision.terminateAiApps}');
    state = state.activity(report: report);
    return report;
  }

  void hold(bool busy) => state = state.activity(busy: busy);
}

void main() {
  late _Actions actions;
  late int verified;
  setUp(() {
    actions = _Actions();
    verified = 0;
  });

  Future<void> mount(
    WidgetTester tester, {
    bool mac = true,
    bool safe = false,
    String code = 'JP',
    Size size = const Size(1060, 900),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TestApp(
        overrides: [
          safeModeProvider.overrideWithValue(safe),
          macEnvironmentProvider.overrideWith(() => actions),
          environmentVerificationProvider.overrideWithValue((
            exit: IpInfo(ip: '192.0.2.1', countryCode: code),
            services: const {
              ServiceTarget.claude: ProbeEntry(
                phase: ProbePhase.fresh,
                value: ServiceCheck(ServiceProbeStatus.available, delay: 88),
              ),
              ServiceTarget.chatgpt: ProbeEntry(phase: ProbePhase.probing),
              ServiceTarget.gemini: ProbeEntry(phase: ProbePhase.failed),
            },
            refresh: () => verified++,
          )),
        ],
        child: MacEnvironmentView(isMacOSOverride: mac),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> reveal(WidgetTester tester, String text) async {
    final scrollable = find.byType(Scrollable).first;
    tester.state<ScrollableState>(scrollable).position.jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text(text).first,
      280,
      scrollable: scrollable,
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) async {
    await reveal(tester, text);
    await tester.tap(find.text(text).first);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'non-macOS page explains availability without starting any probes',
    (tester) async {
      await mount(tester, mac: false);
      expect(find.text('Available on macOS'), findsOneWidget);
      expect(find.byType(SegmentedControl), findsNothing);
      expect(actions.calls, isEmpty);
    },
  );

  testWidgets(
    'hero status, AI exits, direct leak warning and quick actions work cleanly',
    (tester) async {
      actions
        ..directLeak = true
        ..withConflicts = true;
      await mount(tester);
      expect(find.text('Direct AI leak detected'), findsWidgets);
      expect(find.text('Europe/London'), findsWidgets);
      expect(find.text('JP · 192.0.2.1'), findsOneWidget);
      expect(find.text('198.51.100.10'), findsOneWidget);
      expect(find.textContaining('Clash Verge'), findsOneWidget);
      expect(find.textContaining('claude.ai'), findsWidgets);
      expect(find.text('88 ms'), findsOneWidget);
      expect(find.text('Check failed'), findsOneWidget);

      await tapText(tester, 'Re-verify');
      expect(verified, 1);
      expect(actions.calls, ['refresh', 'refresh']);
      await tapText(tester, 'Open browser check');
      expect(actions.calls.last, 'browser');
      await tapText(tester, 'CleanIP score');
      expect(actions.calls.last, 'cleanip');
    },
  );

  testWidgets(
    'exit IP sync, auto-match, region presets, stop-guard and Chrome mode work',
    (tester) async {
      actions.detectedProfile = const EnvironmentProfile(
        countryCode: 'US',
        timezone: 'America/New_York',
        language: 'en-US',
        city: 'New York',
        regionCode: 'US',
        exitIp: '198.51.100.42',
        source: 'Claude',
      );
      await mount(tester, code: 'US');
      expect(find.text('Attention needed'), findsOneWidget);
      expect(find.text('Time zone differs'), findsWidgets);
      expect(find.text('America/New_York'), findsOneWidget);
      expect(find.text('US (New York)'), findsOneWidget);

      await tapText(tester, 'Sync to exit IP');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'sync:America/New_York');

      await reveal(tester, 'Auto-sync when exit IP changes');
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'autoMatch:true');

      await reveal(tester, 'Auto-restore when proxy stops');
      await tester.tap(find.byType(Switch).at(1));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'auto:true');

      await tapText(tester, 'Profile file');
      expect(actions.calls.last, 'mode:profile');
      await tapText(tester, 'None');
      expect(actions.calls.last, 'none');

      await tapText(tester, 'Restore applied settings');
      expect(actions.calls.last, 'restore');

      await tapText(tester, 'Japan');
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'JP');
    },
  );

  testWidgets(
    'matched exit IP timezone shows protected status and matched badge',
    (tester) async {
      actions.detectedProfile = const EnvironmentProfile(
        countryCode: 'GB',
        timezone: 'Europe/London',
        language: 'en-GB',
        city: 'London',
        regionCode: 'UK',
        exitIp: '198.51.100.10',
        source: 'Claude',
      );
      await mount(tester, code: 'GB');
      expect(find.text('Protected & consistent'), findsOneWidget);
      expect(find.text('Time zone matched'), findsWidgets);
    },
  );

  testWidgets(
    'diagnostics tab runs checks, copies scrubbed report and manages system DNS',
    (tester) async {
      String? copied;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copied = (call.arguments as Map)['text'] as String?;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );

      await mount(tester);
      await tapText(tester, 'Diagnostics');
      await tapText(tester, 'Run diagnostics');
      expect(actions.calls.last, 'diag');
      expect(find.text('Local proxy reachable'), findsOneWidget);
      expect(find.text('DNS differs'), findsWidgets);

      await tapText(tester, 'Copy report');
      expect(copied, 'scrubbed-diagnostic-report');

      await tapText(tester, 'USB');
      expect(actions.calls.last, 'USB');
      await tapText(tester, 'Configure DNS');
      final field = find.descendant(
        of: find.byType(InputDialog),
        matching: find.byType(EditableText),
      );
      await tester.enterText(field, 'bad');
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();
      expect(find.byType(InputDialog), findsOneWidget);
      await tester.enterText(field, '');
      await tester.tap(find.text('Submit'));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'Wi-Fi=');

      await tapText(tester, 'Test DNS resolution');
      expect(find.text('DNS timeout'), findsOneWidget);
      expect(find.text('192.0.2.2'), findsOneWidget);
      await tapText(tester, 'Restore this service');
      expect(actions.calls, containsAllInOrder(['probe', 'dns:Wi-Fi']));
    },
  );

  testWidgets(
    'guard tab scans AI apps, toggles stop-guard and runs recovery with force-quit option',
    (tester) async {
      await mount(tester);
      await tapText(tester, 'Guard & Recovery');
      expect(find.text('Claude'), findsOneWidget);
      expect(find.text('Google Chrome'), findsOneWidget);

      await tapText(tester, 'Scan now');
      expect(actions.calls.last, 'scan');

      await reveal(tester, 'Warn before changing or stopping');
      await tester.tap(find.byType(Switch).first);
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'guard:false');

      await reveal(
        tester,
        'Also force-quit running Claude / ChatGPT desktop apps',
      );
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      await tapText(tester, 'Enable network time');
      expect(actions.calls.last, 'time');

      await tapText(tester, 'Restore settings and disconnect');
      final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
      expect(dialog.destructive, true);
      expect(
        find.textContaining('Claude, Google Chrome', findRichText: true),
        findsWidgets,
      );
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(actions.calls.last, 'recover:true');
      await reveal(tester, 'Core — Stop failed');
      expect(find.text('TUN — Done'), findsOneWidget);
    },
  );

  testWidgets(
    'empty and safe mode states keep status readable and host mutations disabled',
    (tester) async {
      actions.empty = true;
      await mount(tester, safe: true, size: const Size(620, 850));
      expect(find.text('Read failed'), findsOneWidget);
      expect(find.text('Unknown'), findsWidgets);
      await tapText(tester, 'Japan');
      expect(find.byType(AlertDialog), findsNothing);
      await tapText(tester, 'Guard & Recovery');
      await tapText(tester, 'Restore settings and disconnect');
      expect(find.byType(AlertDialog), findsNothing);
      expect(actions.calls, ['refresh']);
      actions.hold(true);
      await tester.pump();
      expect(find.byType(ActivityIndicator), findsWidgets);
      actions.hold(false);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'AiGuardStatusPill displays region, mismatch and navigates to aiGuard',
    (tester) async {
      late ProviderContainer container;
      await tester.pumpWidget(
        TestApp(
          overrides: [
            macEnvironmentProvider.overrideWith(() => actions),
            outboundIpProbeProvider.overrideWithValue(
              const RoutedProbeState({
                routedOutbound: ProbeEntry(
                  phase: ProbePhase.fresh,
                  value: IpInfo(ip: '198.51.100.1', countryCode: 'GB'),
                ),
              }),
            ),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              container = ProviderScope.containerOf(context);
              return const Center(child: AiGuardStatusPill());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('AI Protection · UK'), findsOneWidget);
      actions.state = actions.state.copyWith(
        detectedExitProfile: const EnvironmentProfile(
          countryCode: 'US',
          timezone: 'America/New_York',
          language: 'en-US',
          exitIp: '198.51.100.42',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('AI Protection · Time zone differs'), findsOneWidget);
      await tester.tap(find.byType(AiGuardStatusPill));
      await tester.pumpAndSettle();
      expect(container.read(currentPageLabelProvider), PageLabel.aiGuard);
    },
  );
}
