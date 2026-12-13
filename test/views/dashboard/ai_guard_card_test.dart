import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/widgets/ai_guard.dart';
import 'package:fl_clash/views/dashboard/widgets/card.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/host_scaffold.dart';
import '../../helpers/test_app.dart';

const _newYork = EnvironmentProfile(
  countryCode: 'US',
  timezone: 'America/New_York',
  language: 'en-US',
  exitIp: '198.51.100.42',
);

class _Guard extends MacEnvironmentNotifier {
  _Guard(this.initial);

  final MacEnvironmentState initial;
  final calls = <String>[];

  @override
  MacEnvironmentState build() => initial;

  @override
  Future<void> refresh() async => calls.add('refresh');

  @override
  Future<void> setEnabled(bool value) async {
    calls.add('enabled:$value');
    state = state.copyWith(prefs: state.prefs.copyWith(enabled: value));
  }
}

MacEnvironmentState _state({
  bool enabled = true,
  String timezone = 'America/New_York',
  int direct = 0,
  bool detected = true,
}) => MacEnvironmentState(
  prefs: EnvironmentGuardPrefs(enabled: enabled),
  snapshot: EnvironmentSnapshot(EnvironmentJournal(), {
    'timezone': timezone,
    'autoTimezone': false,
    'languages': ['en-US'],
    'locale': 'en_US',
    'chromePolicy': ['en-US', 'en'],
  }, {}),
  detectedExitProfile: detected ? _newYork : null,
  observation: detected
      ? AiExitObservation(
          checkedAt: DateTime(2026, 12, 9),
          proxyRunning: true,
          mixedPort: 7890,
          traces: const {},
          routeSample: AiRouteSample(
            sampled: true,
            proxyCount: 2,
            directCount: direct,
          ),
        )
      : null,
);

void main() {
  late ProviderContainer container;
  late _Guard guard;

  Future<void> pumpCard(
    WidgetTester tester,
    MacEnvironmentState state, {
    DashboardDensity density = DashboardDensity.compact,
    bool safe = false,
    bool expanded = false,
    bool inNavigation = true,
    bool running = false,
    GuardNetworkChecks network = const GuardNetworkChecks(
      tun: true,
      ipv6Off: true,
    ),
  }) async {
    guard = _Guard(state);
    container = ProviderContainer(
      overrides: [
        macEnvironmentProvider.overrideWith(() => guard),
        safeModeProvider.overrideWithValue(safe),
        if (running) runTimeProvider.overrideWithBuild((_, _) => 1),
        guardNetworkChecksProvider.overrideWithValue(network),
        outboundIpProbeProvider.overrideWithValue(
          const RoutedProbeState({
            routedOutbound: ProbeEntry(
              phase: ProbePhase.fresh,
              value: IpInfo(ip: '198.51.100.42', countryCode: 'US'),
            ),
          }),
        ),
        environmentVerificationProvider.overrideWithValue((
          services: const {},
          refresh: () {},
        )),
        currentNavigationItemsStateProvider.overrideWithValue(
          NavigationItemsState(
            value: [
              if (inNavigation)
                NavigationItem(
                  glyph: AppGlyphs.verified,
                  label: PageLabel.aiGuard,
                  builder: (_) => const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    final desktop = density.isDesktop;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          locale: const Locale('en'),
          child: HostScaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: expanded
                    ? 406
                    : desktop
                    ? 190
                    : 380,
                height: expanded
                    ? 176
                    : switch (density) {
                        DashboardDensity.standard => 176,
                        DashboardDensity.compact => 152,
                        DashboardDensity.mobile => null,
                      },
                child: DashboardDensityScope(
                  density: density,
                  scale: 1,
                  child: AiGuardCard(expanded: expanded),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  Color? colorOf(WidgetTester tester, String text) =>
      tester.widget<Text>(find.text(text)).style?.color;

  testWidgets('shows the verdict and the zone it follows without probing', (
    tester,
  ) async {
    await pumpCard(tester, _state());

    expect(find.text('AI Protection'), findsOneWidget);
    expect(find.text('Proxy off'), findsOneWidget);
    expect(find.text('Current checks passed'), findsNothing);
    expect(find.text('America/New_York'), findsOneWidget);
    expect(
      tester.widget<DashboardSwitch>(find.byType(DashboardSwitch)).value,
      isTrue,
    );
    expect(guard.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'the wide header separates the switch from navigation and lists the four checks',
    (tester) async {
      await pumpCard(tester, _state(), expanded: true);
      expect(find.text('DNS'), findsOneWidget);
      expect(find.text('Time zone'), findsOneWidget);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Chrome'), findsOneWidget);
      await tester.tap(find.byType(DashboardSwitch));
      await tester.pump();
      expect(guard.calls, ['enabled:false']);
      expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
      await tester.tap(find.text('Chrome'));
      await tester.pump();
      expect(container.read(currentPageLabelProvider), PageLabel.aiGuard);
    },
  );

  const active = GuardNetworkChecks(
    tun: true,
    ipv6Off: true,
    guarded: true,
    aiExit: 'New York · Dedicated AI 01',
  );

  testWidgets('the dedicated node opens protection and keeps its diagnostics', (
    tester,
  ) async {
    await pumpCard(
      tester,
      _state(timezone: 'Asia/Shanghai'),
      running: true,
      expanded: true,
      network: active,
    );
    expect(find.text('AI exit'), findsOneWidget);
    expect(find.text('Check the system time zone'), findsOneWidget);
    expect(find.text('DNS'), findsOneWidget);
    expect(find.text('198.51.100.42'), findsNothing);
    await tester.tap(find.text(active.aiExit!, findRichText: true).first);
    await tester.pump();
    expect(container.read(currentPageLabelProvider), PageLabel.aiGuard);
    expect(guard.calls, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a pending AI exit differs from an explicit block', (
    tester,
  ) async {
    for (final pending in [true, false]) {
      await pumpCard(
        tester,
        _state(),
        running: true,
        expanded: true,
        network: GuardNetworkChecks(
          tun: true,
          ipv6Off: true,
          guarded: true,
          aiExitPending: pending,
        ),
      );
      expect(
        find.text('No proxy picked; AI traffic is blocked'),
        pending ? findsNothing : findsOneWidget,
      );
      expect(
        find.text('Could not confirm the AI exit. Verify it again.'),
        pending ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('a small window keeps the node and hides stale selections', (
    tester,
  ) async {
    for (final running in [true, false]) {
      await pumpCard(
        tester,
        _state(),
        running: running,
        density: DashboardDensity.mobile,
        network: active,
      );
      expect(
        find.text(active.aiExit!, findRichText: true),
        running ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('the switch turns the guard off and the card says so', (
    tester,
  ) async {
    await pumpCard(tester, _state(detected: false));
    expect(find.text('Proxy off'), findsOneWidget);

    await tester.tap(find.byType(DashboardSwitch));
    await tester.pump();

    expect(guard.calls, ['enabled:false']);
    expect(find.text('Auto-match is off'), findsOneWidget);
    expect(find.text('Disabled'), findsOneWidget);
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
  });

  testWidgets('a mismatch and a direct leak change the verdict and its '
      'colour', (tester) async {
    await pumpCard(tester, _state(timezone: 'Asia/Shanghai'));
    final warn = colorOf(tester, 'Check the system time zone');

    await pumpCard(tester, _state(direct: 1));
    final leak = colorOf(tester, 'Direct AI leak detected');

    expect(warn, isNotNull);
    expect(leak, isNot(warn));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the stopped dashboard keeps incomplete changes visible', (
    tester,
  ) async {
    await pumpCard(
      tester,
      _state(detected: false).copyWith(
        snapshot: EnvironmentSnapshot(
          EnvironmentJournal(original: {'timezone': 'Asia/Shanghai'}),
          {'timezone': 'America/Los_Angeles'},
          {},
        ),
      ),
      expanded: true,
    );
    expect(
      find.text('Settings changed earlier are still in place'),
      findsOneWidget,
    );
    expect(find.text('America/Los_Angeles'), findsOneWidget);
  });

  testWidgets('safe mode shows the state and leaves the switch alone', (
    tester,
  ) async {
    await pumpCard(tester, _state(enabled: false, detected: false), safe: true);

    await tester.tap(find.byType(DashboardSwitch), warnIfMissed: false);
    await tester.pump();

    expect(guard.calls, isEmpty);
    expect(find.text('Auto-match is off'), findsOneWidget);
  });

  testWidgets('a tap opens the page from the sidebar entry or pushes it when '
      'the sidebar has none', (tester) async {
    await pumpCard(tester, _state(), density: DashboardDensity.mobile);
    await tester.tap(find.text('AI Protection'));
    await tester.pump();
    expect(container.read(currentPageLabelProvider), PageLabel.aiGuard);
    expect(find.byType(MacEnvironmentView), findsNothing);

    await pumpCard(
      tester,
      _state(),
      density: DashboardDensity.mobile,
      inNavigation: false,
    );
    await tester.tap(find.text('AI Protection'));
    await tester.pumpAndSettle();
    expect(container.read(currentPageLabelProvider), PageLabel.dashboard);
    expect(find.byType(MacEnvironmentView), findsOneWidget);
  });

  testWidgets('fits the desktop cell in every state', (tester) async {
    for (final density in [
      DashboardDensity.standard,
      DashboardDensity.compact,
    ]) {
      for (final state in [
        _state(),
        _state(enabled: false, detected: false),
        _state(direct: 1),
      ]) {
        await pumpCard(tester, state, density: density);
        expect(tester.takeException(), isNull);
      }
    }
  });
}
