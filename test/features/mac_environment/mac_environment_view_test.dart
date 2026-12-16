import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

class _Actions extends MacEnvironmentNotifier {
  final calls = <String>[];
  final trafficScans = <bool>[];
  bool empty = false;
  bool directLeak = false;
  AiRouteSample? sample;
  bool ipDrift = false;
  bool withConflicts = false;
  bool tunResolver = false;
  bool clean = false;
  bool managed = false;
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
              if (managed) 'chromeManaged': true,
            },
            {},
          ),
          services: ['Wi-Fi', 'USB'],
          selectedService: 'Wi-Fi',
          profiles: ['Default'],
          profile: 'Default',
          dns: [tunResolver ? '198.18.0.2' : '::1'],
          dnsPath: MacDnsPath(
            core: (
              tun: false,
              ipv6Off: false,
              device: '',
              resolvers: const <String>[],
            ),
            routes: tunResolver
                ? const {'198.18.0.2': 'utun18'}
                : const {'::1': 'lo0'},
          ),
          results: const [
            DnsProbeResult('', [], error: 'DNS timeout'),
            DnsProbeResult('::1', ['192.0.2.2']),
          ],
          detectedExitProfile: detectedProfile,
          resolvingExitGeo: resolvingGeo,
          cutOff: cutOff,
          aiProcesses: parseMacProcesses(
            '$pid 501 Sat Dec 12 19:12:01 2026 /Applications/FlClash.app/Contents/MacOS/FlClash\n'
            '4632 501 Sat Dec 12 19:12:00 2026 /Applications/Claude.app/Contents/MacOS/Claude\n'
            '8233 501 Sat Dec 12 19:12:02 2026 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
            const {'Claude': 'Claude', 'Google Chrome': 'Google Chrome'},
          ),
          proxies: MacProxyObservation(
            processes: proxyProcesses(
              '$pid 501 Sat Dec 12 19:12:01 2026 /Applications/FlClash.app/Contents/MacOS/FlClash\n'
              '231 0 Sat Dec 12 19:12:00 2026 /Library/PrivilegedHelperTools/easyai-helper',
            ),
            possible: withConflicts ? const ['Clash Verge'] : const [],
          ),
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
            routeSample:
                sample ??
                AiRouteSample(
                  sampled: true,
                  proxyCount: 4,
                  directCount: directLeak ? 1 : 0,
                  rejectedCount: 1,
                  items: directLeak
                      ? const [
                          AiRouteItem(
                            kind: AiRouteKind.direct,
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
  Future<void> refreshTraffic({required bool scanApps}) async =>
      trafficScans.add(scanApps);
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
  Future<void> setBackgroundAlerts(bool value) async {
    calls.add('alerts:$value');
    state = state.copyWith(
      prefs: state.prefs.copyWith(backgroundAlerts: value),
    );
  }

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
  void disableIpv6() => calls.add('ipv6');
  @override
  Future<void> openBrowser() async => calls.add('browser');

  @override
  Future<void> revealProcess(MacProcess process) async =>
      calls.add('reveal:${process.pid}');

  @override
  Future<void> forceQuitProcess(MacProcess process) async =>
      calls.add('quit:${process.pid}');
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
        proxies: const MacProxyObservation(),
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

  void browser(BrowserCheck? check) => state = state.copyWith(
    checkingBrowser: check == null,
    browserCheck: check,
  );
}

void main() {
  const london = EnvironmentProfile(
    countryCode: 'GB',
    timezone: 'Europe/London',
    language: 'en-GB',
    exitIp: '198.51.100.10',
  );

  late _Actions actions;
  late int verified;
  setUp(() {
    const service = MethodChannel('com.follow.clash.environment');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(service, (_) async => 'unsigned');
    addTearDown(() => messenger.setMockMethodCallHandler(service, null));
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
    int? nodeDelay,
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
          if (network?.aiExit case final proxy?)
            delayProvider(proxyName: proxy).overrideWithValue(nodeDelay),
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
    // The translucent desktop title bar overlays the top of the scroll view.
    await Scrollable.ensureVisible(
      tester.element(find.text(text).first),
      alignment: 0.5,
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
      expect(find.byType(GuardStatusCard), findsNothing);
      expect(actions.calls, isEmpty);
    },
  );

  testWidgets('a Core lost under the guard puts recovery first and prevents '
      'node changes until it restarts', (tester) async {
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
    expect(find.text('Start the proxy to switch nodes'), findsOneWidget);
    expect(find.text('AI exit'), findsOneWidget);
    expect(find.text('Expected Turn on'), findsOneWidget);
    expect(find.text('Expected Turn off'), findsOneWidget);
    expect(find.text('Pick proxy'), findsNothing);
    expect(actions.calls, contains('restart'));
  });

  testWidgets(
    'the selected AI exit, delay and distinct service probes are visible before the checklist',
    (tester) async {
      const network = GuardNetworkChecks(
        tun: true,
        ipv6Off: true,
        guarded: true,
        aiExit: 'London 01',
      );
      await mount(tester, running: true, network: network, nodeDelay: 46);
      expect(find.text('London 01'), findsOneWidget);
      expect(find.text('Delay · 46 ms'), findsOneWidget);
      expect(find.text('Change proxy'), findsOneWidget);
      expect(find.text('Pick proxy'), findsNothing);
      expect(find.text('198.51.100.10'), findsOneWidget);
      expect(find.text('198.51.100.11'), findsOneWidget);
      expect(find.text('GB · LHR · 92 ms'), findsOneWidget);
      expect(find.text('GB · LHR · 110 ms'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Dedicated AI exit')).dy,
        lessThan(tester.getTopLeft(find.text('Consistency checks')).dy),
      );
      await tapText(tester, 'Retest exit');
      expect(verified, 1);
      expect(actions.calls.last, 'observe');
      actions.hold(true);
      await tester.pump();
      final target = find.ancestor(
        of: find.text('Change proxy'),
        matching: find.byType(PressSurface),
      );
      expect(tester.widget<PressSurface>(target.first).onPressed, isNull);
      actions.hold(false);
      await tester.pumpAndSettle();
    },
  );

  testWidgets(
    'an unselected exit exposes a picker without stale observations',
    (tester) async {
      await mount(
        tester,
        running: true,
        network: const GuardNetworkChecks(
          tun: true,
          ipv6Off: true,
          guarded: true,
        ),
      );
      expect(find.text('No proxy picked; AI traffic is blocked'), findsWidgets);
      expect(find.text('Pick proxy'), findsOneWidget);
      expect(find.text('198.51.100.10'), findsNothing);
      expect(find.text('IP stable'), findsNothing);
    },
  );

  testWidgets('the unreported group does not claim that traffic is blocked', (
    tester,
  ) async {
    await mount(
      tester,
      running: true,
      network: const GuardNetworkChecks(
        tun: true,
        ipv6Off: true,
        guarded: true,
        aiExitPending: true,
      ),
    );
    expect(
      find.text('Could not confirm the AI exit. Verify it again.'),
      findsWidgets,
    );
    expect(find.text('No proxy picked; AI traffic is blocked'), findsNothing);
    expect(find.text('Pick proxy'), findsNothing);
    expect(find.text('Retest exit'), findsOneWidget);
  });

  testWidgets(
    'a stopped proxy does not display an old service IP or a change button',
    (tester) async {
      await mount(
        tester,
        network: const GuardNetworkChecks(
          tun: true,
          ipv6Off: true,
          guarded: true,
          aiExit: 'London 01',
        ),
      );
      expect(find.text('Start the proxy to switch nodes'), findsOneWidget);
      expect(find.text('198.51.100.10'), findsNothing);
      expect(find.text('Retest exit'), findsNothing);
      expect(find.text('Change proxy'), findsNothing);
    },
  );

  testWidgets(
    'a long node remains a single accessible switch target in narrow windows',
    (tester) async {
      const name =
          'Long node label — London 02 — Premium provider — 4K streaming (UK)';
      await mount(
        tester,
        running: true,
        size: const Size(395, 720),
        network: const GuardNetworkChecks(
          tun: true,
          ipv6Off: true,
          guarded: true,
          aiExit: name,
        ),
      );
      expect(find.text(name), findsOneWidget);
      expect(find.text('Change proxy'), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Change proxy')).dy,
        lessThan(tester.getTopLeft(find.text('Consistency checks')).dy),
      );
      expect(find.textContaining('Delay ·'), findsNothing);
    },
  );

  testWidgets('the complete selected node row opens the picker', (
    tester,
  ) async {
    var picks = 0;
    const node = 'Paris 01';
    await tester.pumpWidget(
      TestApp(
        overrides: [delayProvider(proxyName: node).overrideWithValue(77)],
        child: AiExitsCard(
          state: const MacEnvironmentState(),
          verification: (services: const {}, refresh: () {}),
          network: const GuardNetworkChecks(
            tun: true,
            ipv6Off: true,
            guarded: true,
            aiExit: node,
          ),
          running: true,
          writable: true,
          onPick: () => picks++,
          onOpenCleanIp: () {},
          onRefresh: () {},
        ),
      ),
    );
    await tester.tap(find.text(node));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change proxy'));
    await tester.pumpAndSettle();
    expect(picks, 2);
  });

  testWidgets('one page shows the status, the checklist and the AI exits, with '
      'a direct leak on top', (tester) async {
    actions
      ..directLeak = true
      ..withConflicts = true;
    await mount(tester, running: true);
    expect(find.text('Region & language'), findsOneWidget);
    expect(find.text('Direct AI leak detected'), findsWidgets);
    expect(find.text('Consistency checks'), findsOneWidget);
    expect(find.text('Europe/London'), findsWidgets);
    expect(
      find.text('Enable AI Protection to choose a dedicated proxy'),
      findsOneWidget,
    );
    expect(find.text('Pick proxy'), findsNothing);
    expect(find.textContaining('Expected'), findsNothing);
    expect(
      find.textContaining('Settings changed earlier are still in place'),
      findsOneWidget,
    );
    expect(find.text('198.51.100.10'), findsOneWidget);
    expect(find.textContaining('Clash Verge'), findsOneWidget);
    expect(find.textContaining('claude.ai'), findsWidgets);
    expect(find.text('88 ms'), findsOneWidget);
    expect(find.text('Check failed'), findsOneWidget);

    await tapText(tester, 'Retest exit');
    expect(verified, 1);
    expect(actions.calls, ['refresh', 'observe']);
    await tapText(tester, 'Open browser check');
    expect(actions.calls.last, 'browser');
    await tapText(tester, 'CleanIP score');
    expect(actions.calls.last, 'cleanip');
  });

  testWidgets(
    'browser check presents separate language and timezone evidence',
    (tester) async {
      actions.detectedProfile = london;
      await mount(tester);
      actions.browser(null);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Waiting for the local browser check'),
        findsOneWidget,
      );
      actions.browser(
        const BrowserCheck(
          acceptLanguage: 'en-GB',
          languages: ['en-GB', 'en'],
          timezone: 'Asia/Seoul',
          chrome: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Accept-Language'), findsOneWidget);
      expect(find.textContaining('navigator.languages'), findsOneWidget);
      expect(find.textContaining('Asia/Seoul'), findsOneWidget);
      expect(
        find.textContaining('Differs from target settings'),
        findsOneWidget,
      );
    },
  );

  testWidgets('a saved browser reading is compared against the new exit', (
    tester,
  ) async {
    actions.detectedProfile = const EnvironmentProfile(
      countryCode: 'US',
      timezone: 'America/New_York',
      language: 'en-US',
      regionCode: 'US',
      exitIp: '198.51.100.42',
    );
    await mount(tester, code: 'US');
    actions.browser(
      const BrowserCheck(
        acceptLanguage: 'en-GB',
        languages: ['en-GB'],
        timezone: 'Europe/London',
        chrome: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Differs from target settings'), findsOneWidget);
    await tapText(tester, 'Region & language');
    expect(find.text('Automatically check browser'), findsOneWidget);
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
    expect(find.text('Check the system time zone'), findsOneWidget);
    expect(find.textContaining('US (New York)'), findsOneWidget);
    expect(find.textContaining('Expected en-US'), findsNWidgets(2));
    expect(find.textContaining('Browser not verified'), findsOneWidget);
    expect(find.text('Using system DNS'), findsOneWidget);

    await tapText(tester, 'Expand');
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
    final switches = find.byType(Switch);
    expect(switches, findsNWidgets(2));
    await tester.tap(switches.first);
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'enabled:true');
    expect(tester.widget<Switch>(switches.first).value, true);
    await reveal(tester, 'Background notifications');
    expect(tester.widget<Switch>(switches.last).value, false);
    await tester.tap(switches.last);
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'alerts:true');
    expect(tester.widget<Switch>(switches.last).value, true);
    expect(tester.widget<Switch>(switches.first).value, true);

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
    await tapText(tester, 'Region & language');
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

  testWidgets('with the proxy stopped the network rows stay neutral, and a '
      'resolver routed to a different utun is named as another TUN', (
    tester,
  ) async {
    actions
      ..withConflicts = true
      ..tunResolver = true
      ..detectedProfile = london;
    await mount(tester, code: 'GB');
    expect(find.text('Auto-match is off'), findsOneWidget);
    expect(find.textContaining('to review'), findsNothing);
    expect(find.text('Handled by another TUN'), findsOneWidget);
    expect(find.text('198.18.0.2 → utun18'), findsOneWidget);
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
    expect(find.text('TUN · Disabled'), findsOneWidget);
    expect(
      find.textContaining('may conflict with FlClash Guard'),
      findsOneWidget,
    );
    expect(find.text('Handled by another TUN'), findsOneWidget);
    expect(find.textContaining('to review'), findsOneWidget);
  });

  testWidgets(
    'managed language conflicts are visible and never offer a policy change',
    (tester) async {
      actions
        ..managed = true
        ..chromePolicy = const ['en-US', 'en']
        ..detectedProfile = london;
      await mount(tester, code: 'GB');
      expect(find.textContaining('chrome://policy'), findsOneWidget);
      expect(find.text('Chrome language locked by policy'), findsOneWidget);
      expect(find.text('Sync to exit IP'), findsNothing);
      await tapText(tester, 'Region & language');
      expect(
        find.textContaining('ForcedLanguages · en-US, en'),
        findsOneWidget,
      );
      expect(find.text('Profile file'), findsNothing);
      expect(find.text('User preference'), findsNothing);
    },
  );

  testWidgets('Chrome without a forced language reads as following the '
      'system', (tester) async {
    actions
      ..chromePolicy = null
      ..detectedProfile = london;
    await mount(tester, code: 'GB');
    expect(find.text('Follow system · en-GB'), findsOneWidget);
    expect(find.text('Auto-match is off'), findsOneWidget);
    expect(find.text('Sync to exit IP'), findsNothing);
  });

  testWidgets('a matched exit keeps the guard off and hides the sync', (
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
    expect(find.text('Auto-match is off'), findsOneWidget);
    expect(find.text('Sync to exit IP'), findsNothing);
    expect(find.textContaining('Expected'), findsNothing);
  });

  testWidgets(
    'warnings precede folded passes and blocked samples never read as healthy',
    (tester) async {
      actions
        ..managed = true
        ..chromePolicy = const ['en-US', 'en']
        ..detectedProfile = london;
      await mount(tester, running: true);
      expect(find.text('Chrome language locked by policy'), findsOneWidget);
      expect(find.text('Check AI routing'), findsOneWidget);
      expect(find.text('Matches target settings'), findsNothing);
      expect(find.text('All samples proxied'), findsNothing);
      expect(find.text('4 passed'), findsOneWidget);
      expect(find.text('Time zone'), findsNothing);
      await tapText(tester, 'Expand');
      expect(
        tester.getTopLeft(find.text('Time zone')).dy,
        greaterThan(tester.getTopLeft(find.text('Chrome language')).dy),
      );
      await tapText(tester, 'Collapse');
      expect(find.text('Time zone'), findsNothing);
    },
  );

  testWidgets('overview cards share edges even as checks expand', (
    tester,
  ) async {
    actions
      ..managed = true
      ..chromePolicy = const ['en-US', 'en']
      ..detectedProfile = london;
    await mount(
      tester,
      running: true,
      size: const Size(1150, 906),
      network: const GuardNetworkChecks(
        guarded: true,
        aiExit: 'London 02',
        tun: true,
        ipv6Off: true,
      ),
    );
    Rect rect(Type type) => tester.getRect(find.byType(type));
    final left = rect(AiExitsCard);
    final right = rect(AiTrafficCard);
    final header = rect(GuardStatusCard);
    final checks = rect(GuardChecklistCard);
    expect(left.size, right.size);
    expect(left.top, right.top);
    expect(right.left - left.right, left.top - header.bottom);
    expect(checks.top - left.bottom, right.left - left.right);
    expect(checks.left, header.left);
    expect(checks.right, header.right);
    expect(checks.left, left.left);
    expect(checks.right, right.right);
    expect(
      tester.getCenter(find.text('Dedicated AI exit')).dy,
      tester.getCenter(find.text('Live AI traffic').first).dy,
    );
    expect(find.text('80%'), findsOneWidget);
    expect(find.text('20%'), findsOneWidget);
    await tapText(tester, 'Expand');
    expect(rect(GuardChecklistCard).height, greaterThan(checks.height));
    expect(rect(AiTrafficCard).size, right.size);
    expect(rect(AiExitsCard).bottom, rect(AiTrafficCard).bottom);
    tester.view.physicalSize = const Size(570, 850);
    await tester.pumpAndSettle();
    expect(rect(AiTrafficCard).top, greaterThan(rect(AiExitsCard).bottom));
    expect(
      rect(GuardChecklistCard).top,
      greaterThan(rect(AiTrafficCard).bottom),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the chart opens app routes with the observed chain, filters and separate background traffic',
    (tester) async {
      const web = AiRouteItem(
        kind: AiRouteKind.proxy,
        process: 'Google Chrome',
        host: 'chatgpt.com',
        rule: 'DomainSuffix',
        chain: ['United States 01', 'Fastest', aiGuardGroupName],
      );
      actions.sample = const AiRouteSample(
        sampled: true,
        proxyCount: 2,
        directCount: 1,
        items: [
          web,
          web,
          AiRouteItem(
            kind: AiRouteKind.direct,
            process: '',
            host: 'claude.ai',
            rule: 'Match',
            chain: ['DIRECT'],
          ),
        ],
        otherAppItems: [
          AiRouteItem(
            kind: AiRouteKind.rejected,
            process: 'ChatGPT',
            host: 'telemetry.test',
            rule: 'Match',
            chain: ['REJECT'],
          ),
        ],
      );
      await mount(tester, running: true);
      await tapText(tester, 'Live AI traffic');
      expect(find.byType(AiAppRoutesCard), findsOneWidget);
      expect(find.text('Google Chrome'), findsWidgets);
      expect(find.text('AI exit → Fastest → United States 01'), findsOneWidget);
      expect(find.text('× 2'), findsOneWidget);
      expect(find.text('Unknown source'), findsOneWidget);
      expect(find.text('telemetry.test'), findsOneWidget);
      await tapText(tester, 'Direct  1');
      expect(find.text('claude.ai'), findsOneWidget);
      expect(find.text('chatgpt.com'), findsNothing);
      final scans = actions.trafficScans.length;
      await tester.pump(const Duration(seconds: 4));
      expect(actions.trafficScans.length, greaterThan(scans));
      expect(actions.trafficScans.last, isTrue);
      tester.view.physicalSize = const Size(390, 800);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('open apps do not imply a route when the proxy is off', (
    tester,
  ) async {
    await mount(tester);
    await tapText(tester, 'Apps & routes');
    expect(find.text('Google Chrome'), findsOneWidget);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.byType(AiTrafficCard), findsNothing);
    expect(find.text('All samples proxied'), findsNothing);
    expect(find.text('Proxy off'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
  });

  testWidgets('an empty sample cannot report a successful share', (
    tester,
  ) async {
    actions.sample = const AiRouteSample(sampled: true);
    await mount(tester, running: true);
    final panel = find.byType(AiTrafficCard);
    expect(find.descendant(of: panel, matching: find.text('0%')), findsNothing);
    expect(
      find.descendant(of: panel, matching: find.text('100%')),
      findsNothing,
    );
    expect(
      find.descendant(of: panel, matching: find.text('—')),
      findsNWidgets(4),
    );
    expect(find.text('All samples proxied'), findsNothing);
  });

  testWidgets('only verified proxy samples get the success label', (
    tester,
  ) async {
    actions.sample = const AiRouteSample(sampled: true, proxyCount: 4);
    await mount(tester, running: true);
    expect(find.text('All samples proxied'), findsOneWidget);
    expect(find.text('Matches target settings'), findsNothing);
  });

  testWidgets(
    'narrow navigation wraps, hides other panels and clears force-quit',
    (tester) async {
      await mount(tester, size: const Size(420, 740));
      expect(find.widgetWithText(Chip, 'Overview'), findsOneWidget);
      await tapText(tester, 'Restore');
      await reveal(
        tester,
        'Also force-quit running Claude / ChatGPT desktop apps',
      );
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      await tapText(tester, 'DNS');
      expect(find.byType(EmergencyRecoveryCard), findsNothing);
      expect(find.byType(SystemDnsCard), findsOneWidget);
      await tapText(tester, 'Restore');
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    },
  );

  testWidgets('the region tab holds the '
      'manual region and the Chrome method', (tester) async {
    await mount(tester);
    expect(find.text('Japan'), findsNothing);
    expect(find.text('Run diagnostics'), findsNothing);

    await tapText(tester, 'Region & language');
    expect(find.textContaining('Developer ID'), findsOneWidget);
    expect(find.text('User preference'), findsOneWidget);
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

    await tapText(tester, 'United Arab Emirates (Dubai)');
    expect(find.byType(AlertDialog), findsOneWidget);
    for (final line in [
      'Time zone · Asia/Dubai',
      'Language · en-US',
      'Regional format · en_AE',
    ]) {
      expect(find.textContaining(line, findRichText: true), findsOneWidget);
    }
    await tester.tap(find.text('Confirm'));
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'AE');

    await tapText(tester, 'Overview');
    expect(find.text('Japan'), findsNothing);
  });

  testWidgets(
    'diagnostics and DNS have separate sections with report and per-service actions',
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

      await tapText(tester, 'DNS');
      expect(find.text('Copy report'), findsNothing);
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

  testWidgets('only confirmed process actions target a specific PID', (
    tester,
  ) async {
    await mount(tester);
    await tapText(tester, 'Apps & routes');
    expect(find.text('PID 4632'), findsOneWidget);
    expect(
      find.text('/Applications/Claude.app/Contents/MacOS/Claude'),
      findsOneWidget,
    );
    await tapText(tester, 'Show in Finder');
    expect(actions.calls.last, 'reveal:4632');
    await tapText(tester, 'Force Quit');
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).destructive,
      isTrue,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(actions.calls, isNot(contains('quit:4632')));
    await tapText(tester, 'Force Quit');
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Force Quit'),
      ),
    );
    await tester.pumpAndSettle();
    expect(actions.calls.last, 'quit:4632');
    await tapText(tester, 'Diagnostics');
    expect(find.text('PID 231'), findsOneWidget);
    expect(find.text('View only'), findsOneWidget);
    expect(find.text('Force Quit'), findsNothing);
    await tapText(tester, 'Show in Finder');
    expect(actions.calls.last, 'reveal:231');
  });

  testWidgets('safe mode offers process locations without termination', (
    tester,
  ) async {
    await mount(tester, safe: true);
    await tapText(tester, 'Apps & routes');
    expect(find.text('Show in Finder'), findsNWidgets(2));
    expect(find.text('Force Quit'), findsNothing);
  });

  testWidgets('recovery scans AI apps and offers an optional force-quit', (
    tester,
  ) async {
    await mount(tester);
    await tapText(tester, 'Restore');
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
  });

  testWidgets(
    'empty and safe mode states keep status readable and host mutations disabled',
    (tester) async {
      actions.empty = true;
      await mount(tester, safe: true, size: const Size(620, 850));
      expect(find.text('Read failed'), findsOneWidget);
      expect(find.text('Unknown'), findsWidgets);
      final switches = find.byType(Switch);
      expect(switches, findsNWidgets(2));
      for (final toggle in tester.widgetList<Switch>(switches)) {
        expect(toggle.onChanged, isNull);
      }
      await tapText(tester, 'Turn on');
      await tapText(tester, 'Region & language');
      await tapText(tester, 'Japan');
      expect(find.byType(AlertDialog), findsNothing);
      await tapText(tester, 'Restore');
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
