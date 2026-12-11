import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

class _Actions extends MacEnvironmentNotifier {
  final calls = <String>[];
  bool empty = false;
  bool directLeak = false;
  bool ipDrift = false;
  bool withConflicts = false;
  bool tunResolver = false;
  bool clean = false;
  List<String>? cutOff;
  List<String>? chromePolicy = const ['en-GB', 'en'];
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
              original: {if (!clean) 'dns:Wi-Fi': <String>[]},
              region: 'UK',
            ),
            {
              'timezone': 'Europe/London',
              'autoTimezone': false,
              'languages': ['en-GB'],
              'locale': 'en_GB',
              'chromePolicy': chromePolicy,
            },
            {},
          ),
          services: ['Wi-Fi', 'USB'],
          selectedService: 'Wi-Fi',
          profiles: ['Default'],
          profile: 'Default',
          dns: [tunResolver ? '198.18.0.2' : '::1'],
          results: const [
            DnsProbeResult('', [], error: 'DNS timeout'),
            DnsProbeResult('::1', ['192.0.2.2']),
          ],
          detectedExitProfile: detectedProfile,
          resolvingExitGeo: resolvingGeo,
          cutOff: cutOff,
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
  Future<void> applyRegion(EnvironmentRegion region) async =>
      calls.add(region.code);
  @override
  Future<void> restore({
    String? exactKey,
    GuardRestoreCause cause = GuardRestoreCause.manual,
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
  Future<void> syncToExitIp() async =>
      calls.add('sync:${state.detectedExitProfile?.timezone}');

  @override
  Future<void> setEnabled(bool value) async {
    calls.add('enabled:$value');
    state = state.copyWith(prefs: state.prefs.copyWith(enabled: value));
  }

  @override
  Future<void> setHomeTimezone(String zone) async {
    calls.add('home:$zone');
    state = state.copyWith(prefs: state.prefs.copyWith(homeTimezone: zone));
  }

  @override
  void enableTun() => calls.add('tun');
  @override
  void restartProxy() => calls.add('restart');
  @override
  void openAiExitGroup() => calls.add('pick');
  @override
  void disableIpv6() => calls.add('ipv6');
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
    bool running = false,
    String code = 'JP',
    Size size = const Size(1060, 900),
    GuardNetworkChecks? network,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TestApp(
        overrides: [
          safeModeProvider.overrideWithValue(safe),
          if (running) runTimeProvider.overrideWithBuild((_, _) => 1),
          macEnvironmentProvider.overrideWith(() => actions),
          if (network != null)
            guardNetworkChecksProvider.overrideWithValue(network),
          environmentVerificationProvider.overrideWithValue((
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

  Future<void> openAdvanced(WidgetTester tester) => tapText(tester, 'Advanced');

  testWidgets(
    'non-macOS page explains availability without starting any probes',
    (tester) async {
      await mount(tester, mac: false);
      expect(find.text('Available on macOS'), findsOneWidget);
      expect(find.byType(GuardStatusCard), findsNothing);
      expect(actions.calls, isEmpty);
    },
  );

  testWidgets('a Core lost under the guard puts the cut-off on top with a '
      'restart, and the AI exit row blocks until a proxy is picked', (
    tester,
  ) async {
    actions
      ..clean = true
      ..cutOff = const ['Claude', 'Claude Code'];
    await mount(
      tester,
      running: true,
      network: const GuardNetworkChecks(
        tun: true,
        ipv6Off: true,
        guarded: true,
      ),
    );
    expect(find.text('The core quit unexpectedly'), findsOneWidget);
    expect(find.text('Claude is cut off'), findsOneWidget);
    expect(
      find.textContaining('Claude、Claude Code were force quit'),
      findsOneWidget,
    );
    await tapText(tester, 'Restart proxy');
    await reveal(tester, 'No proxy picked; AI traffic is blocked');
    expect(find.text('AI exit'), findsOneWidget);
    expect(find.text('Fixed while the AI guard is on'), findsNWidgets(2));
    await tapText(tester, 'Pick proxy');
    expect(actions.calls, containsAllInOrder(['restart', 'pick']));
  });

  testWidgets('one page shows the status, the checklist and the AI exits, with '
      'a direct leak on top', (tester) async {
    actions
      ..directLeak = true
      ..withConflicts = true;
    await mount(tester);
    expect(find.byType(SegmentedControl), findsNothing);
    expect(find.text('Direct AI leak detected'), findsWidgets);
    expect(find.text('Consistency checks'), findsOneWidget);
    expect(find.text('Europe/London'), findsWidgets);
    expect(find.text('Proxy off'), findsOneWidget);
    expect(find.textContaining('Expected'), findsNothing);
    expect(
      find.textContaining('Settings changed earlier are still in place'),
      findsOneWidget,
    );
    expect(find.text('198.51.100.10'), findsOneWidget);
    expect(find.text('Clash Verge'), findsOneWidget);
    expect(find.textContaining('claude.ai'), findsWidgets);
    expect(find.text('88 ms'), findsOneWidget);
    expect(find.text('Check failed'), findsOneWidget);

    await tapText(tester, 'Re-verify');
    expect(verified, 1);
    expect(actions.calls, ['refresh', 'observe']);
    await tapText(tester, 'Open browser check');
    expect(actions.calls.last, 'browser');
    await tapText(tester, 'CleanIP score');
    expect(actions.calls.last, 'cleanip');
  });

  testWidgets('a mismatch lists what differs and offers the sync, the switch '
      'and the network fixes', (tester) async {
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
    expect(find.textContaining('US (New York)'), findsOneWidget);
    expect(find.text('Expected en-US'), findsNWidgets(2));
    expect(find.text('Using system DNS'), findsOneWidget);

    expect(find.text('Claude exit'), findsOneWidget);
    expect(
      find.text(
        'Expected America/New_York · Based on: Claude exit 198.51.100.42',
      ),
      findsOneWidget,
    );

    await tapText(tester, 'Sync to exit IP');
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.text('Based on: Claude exit · 198.51.100.42 · US (New York)'),
      findsOneWidget,
    );
    expect(find.text('Europe/London'), findsWidgets);
    await tester.tap(find.text('Not Now'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions.calls, isNot(contains('sync:America/New_York')));

    await tapText(tester, 'Sync to exit IP');
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions.calls.last, 'sync:America/New_York');

    await reveal(tester, 'Match environment to exit');
    expect(find.byType(Switch), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'enabled:true');
    expect(tester.widget<Switch>(find.byType(Switch)).value, true);

    await tapText(tester, 'Turn on');
    expect(actions.calls.last, 'tun');
    await tapText(tester, 'Turn off');
    expect(actions.calls.last, 'ipv6');

    await tapText(tester, 'Restore applied settings');
    expect(actions.calls.last, 'restore');
  });

  testWidgets('the local zone a restore goes back to is shown and can be '
      'corrected; a running proxy with no AI exit abroad says so', (
    tester,
  ) async {
    actions.clean = true;
    await mount(tester, running: true);
    expect(find.text('No AI exit abroad'), findsOneWidget);
    expect(find.textContaining('so nothing is changed'), findsOneWidget);
    expect(find.textContaining('Expected'), findsNothing);
    expect(find.text('Local time zone'), findsOneWidget);
    expect(find.textContaining('Recorded at the first change'), findsOneWidget);

    await tapText(tester, 'Edit');
    final field = find.descendant(
      of: find.byType(InputDialog),
      matching: find.byType(EditableText),
    );
    expect(tester.widget<EditableText>(field).controller.text, 'Europe/London');
    await tester.enterText(field, 'Shanghai');
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();
    expect(find.byType(InputDialog), findsOneWidget);
    expect(actions.calls, isNot(contains('home:Shanghai')));
    await tester.enterText(field, ' Asia/Shanghai ');
    await tester.tap(find.text('Submit'));
    await tester.pumpAndSettle();
    expect(find.byType(InputDialog), findsNothing);
    expect(actions.calls.last, 'home:Asia/Shanghai');
    expect(find.text('Asia/Shanghai'), findsOneWidget);
  });

  const london = EnvironmentProfile(
    countryCode: 'GB',
    timezone: 'Europe/London',
    language: 'en-GB',
    exitIp: '198.51.100.10',
  );

  testWidgets('with the proxy stopped the network rows stay neutral, and a '
      'resolver in the TUN block is named as another TUN', (tester) async {
    actions
      ..withConflicts = true
      ..tunResolver = true
      ..detectedProfile = london;
    await mount(tester, code: 'GB');
    expect(find.text('Protected & consistent'), findsOneWidget);
    expect(find.textContaining('to review'), findsNothing);
    expect(find.text('Handled by another TUN'), findsOneWidget);
    expect(find.text('198.18.0.2'), findsOneWidget);
    expect(find.text('Clash Verge'), findsOneWidget);
    expect(find.text('Turn on'), findsOneWidget);
  });

  testWidgets('while the proxy runs, another proxy app and an idle TUN ask '
      'for attention', (tester) async {
    actions
      ..withConflicts = true
      ..tunResolver = true
      ..detectedProfile = london;
    await mount(tester, code: 'GB', running: true);
    expect(find.text('Attention needed'), findsOneWidget);
    expect(find.textContaining('may conflict with FlClash'), findsOneWidget);
    expect(find.text('Handled by another TUN'), findsOneWidget);
    expect(find.textContaining('to review'), findsOneWidget);
  });

  testWidgets('Chrome without a forced language reads as following the '
      'system', (tester) async {
    actions
      ..chromePolicy = null
      ..detectedProfile = london;
    await mount(tester, code: 'GB');
    expect(find.text('Follow system · en-GB'), findsOneWidget);
    expect(find.text('Protected & consistent'), findsOneWidget);
    expect(find.text('Sync to exit IP'), findsNothing);
  });

  testWidgets('a matched exit reads as protected and hides the sync', (
    tester,
  ) async {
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
    expect(find.text('Sync to exit IP'), findsNothing);
    expect(find.textContaining('Expected'), findsNothing);
  });

  testWidgets('the advanced section stays folded until asked and holds the '
      'manual region and the Chrome method', (tester) async {
    await mount(tester);
    expect(find.text('Japan'), findsNothing);
    expect(find.text('Run diagnostics'), findsNothing);

    await openAdvanced(tester);
    await tapText(tester, 'Profile file');
    expect(actions.calls.last, 'mode:profile');
    final none = find.widgetWithText(Chip, 'None');
    await tester.ensureVisible(none);
    await tester.pumpAndSettle();
    await tester.tap(none);
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'none');

    await tapText(tester, 'Japan');
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(actions.calls.last, 'JP');

    await openAdvanced(tester);
    expect(find.text('Japan'), findsNothing);
  });

  testWidgets(
    'advanced runs diagnostics, copies the scrubbed report and manages DNS',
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
      await openAdvanced(tester);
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
    'advanced scans AI apps and runs recovery with the force-quit option',
    (tester) async {
      await mount(tester);
      await openAdvanced(tester);
      await tapText(tester, 'Scan now');
      expect(actions.calls.last, 'scan');
      expect(find.text('Enable network time'), findsNothing);

      await reveal(
        tester,
        'Also force-quit running Claude / ChatGPT desktop apps',
      );
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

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
      await tester.tap(find.byType(Switch));
      await tapText(tester, 'Turn on');
      await openAdvanced(tester);
      await tapText(tester, 'Japan');
      expect(find.byType(AlertDialog), findsNothing);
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
}
