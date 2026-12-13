import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/features/form/selection_sheet.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

const _group = Group(
  type: GroupType.Selector,
  name: aiGuardGroupName,
  hidden: false,
  now: 'Start',
  testUrl: 'https://example.org/check',
  all: [
    Proxy(name: 'REJECT', type: 'Reject'),
    Proxy(name: 'DIRECT', type: 'Direct'),
    Proxy(name: 'Local', type: 'Direct'),
    Proxy(name: 'Nested', type: 'Selector'),
    Proxy(name: 'Start', type: 'SS'),
    Proxy(name: 'Second', type: 'Socks5'),
  ],
);

class _Guard extends MacEnvironmentNotifier {
  int probes = 0;

  @override
  MacEnvironmentState build() => MacEnvironmentState(
    snapshot: EnvironmentSnapshot(EnvironmentJournal(), {}, {}),
    prefs: const EnvironmentGuardPrefs(enabled: true),
    browserCheck: const BrowserCheck(
      acceptLanguage: 'en-GB',
      languages: ['en-GB'],
      timezone: 'Europe/London',
      chrome: true,
    ),
  );

  @override
  Future<void> refresh() async {}

  @override
  Future<void> refreshObservation() async {
    probes++;
  }
}

class _Proxies extends ProxiesAction {
  final picks = <(String, String)>[];
  bool confirm = true;

  @override
  void build() {}

  @override
  Future<void> changeProxy({
    required String groupName,
    required String proxyName,
  }) async {
    picks.add((groupName, proxyName));
    ref
        .read(profilesActionProvider.notifier)
        .updateCurrentSelectedMap(groupName, proxyName);
  }

  @override
  Future<void> updateGroups() async {
    if (!confirm) return;
    ref.read(groupsProvider.notifier).value = [
      _group.copyWith(now: picks.last.$2),
    ];
  }
}

void main() {
  late ProviderContainer container;
  late _Guard guard;
  late _Proxies proxies;
  int refreshes = 0;

  setUp(() {
    guard = _Guard();
    proxies = _Proxies();
    refreshes = 0;
    container = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(false),
        aiGuardActiveProvider.overrideWithBuild((_, _) => true),
        runTimeProvider.overrideWithBuild((_, _) => 1),
        profilesProvider.overrideWith(
          () => TestProfiles([
            const Profile(
              id: 3,
              currentGroupName: 'Ordinary',
              selectedMap: {'Ordinary': 'Keep'},
              autoUpdateDuration: Duration.zero,
            ),
          ]),
        ),
        macEnvironmentProvider.overrideWith(() => guard),
        proxiesActionProvider.overrideWith(() => proxies),
        environmentVerificationProvider.overrideWithValue((
          services: const {},
          refresh: () => refreshes++,
        )),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(currentProfileIdProvider.notifier).value = 3;
    container.read(currentPageLabelProvider.notifier).toPage(PageLabel.aiGuard);
    container.listen(queryProvider(QueryTag.proxies), (_, _) {});
    container.read(queryProvider(QueryTag.proxies).notifier).value = 'old';
    container.listen(groupsProvider, (_, _) {});
    container.read(groupsProvider.notifier).value = [_group];
    container.read(delayDataSourceProvider.notifier).value = {
      _group.testUrl!: {'Second': 57},
    };
  });

  Future<void> open(WidgetTester tester) async {
    const size = Size(1100, 860);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const TestApp(child: MacEnvironmentView(isMacOSOverride: true)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Change proxy'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'switches the dedicated exit and keeps the local browser reading',
    (tester) async {
      await open(tester);
      expect(find.byType(SelectionSheet<String>), findsOneWidget);
      for (final name in ['DIRECT', 'Local', 'Nested', 'REJECT', 'Keep']) {
        expect(find.text(name), findsNothing);
      }
      expect(find.text('Block AI traffic'), findsOneWidget);
      expect(find.text('57 ms'), findsOneWidget);
      await tester.tap(find.text('Second'));
      await tester.pumpAndSettle();
      expect(find.byType(SelectionSheet<String>), findsNothing);
      expect(proxies.picks, [(aiGuardGroupName, 'Second')]);
      expect(container.read(guardNetworkChecksProvider).aiExit, 'Second');
      expect(
        container.read(macEnvironmentProvider).browserCheck?.timezone,
        'Europe/London',
      );
      expect((refreshes, guard.probes), (1, 1));
      expect(container.read(currentPageLabelProvider), PageLabel.aiGuard);
      expect(container.read(queryProvider(QueryTag.proxies)), 'old');
      final profile = container.read(currentProfileProvider)!;
      expect(profile.currentGroupName, 'Ordinary');
      expect(profile.selectedMap, {
        'Ordinary': 'Keep',
        aiGuardGroupName: 'Second',
      });
    },
  );

  testWidgets('blocking is an explicit choice and keeps the picker available', (
    tester,
  ) async {
    await open(tester);
    await tester.tap(find.text('Block AI traffic'));
    await tester.pumpAndSettle();
    expect(proxies.picks, [(aiGuardGroupName, 'REJECT')]);
    expect(find.text('Pick proxy'), findsOneWidget);
    final checks = container.read(guardNetworkChecksProvider);
    expect(checks.aiExit, isNull);
    expect(checks.aiExitPending, isFalse);
  });

  testWidgets('a lost selection is unknown and never claims blocking', (
    tester,
  ) async {
    await open(tester);
    container.read(groupsProvider.notifier).value = [];
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
    final network = container.read(guardNetworkChecksProvider);
    final status = resolveAiGuardStatus(
      network: network,
      state: container.read(macEnvironmentProvider),
      running: true,
    );
    expect(network.aiExitPending, isTrue);
    expect(status[GuardCheckId.aiExit].status, GuardCheckStatus.unknown);
    expect(proxies.picks, isEmpty);
  });

  testWidgets('stale, invalid and repeated picks are ignored', (tester) async {
    final actions = container.read(macEnvironmentProvider.notifier);
    await actions.changeAiExit(2, 'Second');
    for (final invalid in ['Start', 'DIRECT', 'Local', 'Other', 'Nested']) {
      await actions.changeAiExit(3, invalid);
    }
    container.read(runTimeProvider.notifier).value = null;
    await actions.changeAiExit(3, 'Second');
    expect(proxies.picks, isEmpty);
    expect(guard.probes, 0);
  });

  testWidgets('the optimistic profile name never overrides the actual exit', (
    tester,
  ) async {
    proxies.confirm = false;
    await open(tester);
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(container.read(guardNetworkChecksProvider).aiExit, 'Start');
    expect(container.read(macEnvironmentProvider).error, isNotNull);
    proxies.confirm = true;
    await tester.tap(find.text('Retest exit'));
    await tester.pumpAndSettle();
    expect(container.read(guardNetworkChecksProvider).aiExit, 'Second');
    expect(container.read(macEnvironmentProvider).error, isNull);
    expect(proxies.picks, hasLength(1));
  });
}
