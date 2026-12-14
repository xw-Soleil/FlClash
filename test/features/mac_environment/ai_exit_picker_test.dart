import 'dart:async';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/compute.dart';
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

const _nonNodes = [
  Proxy(name: 'REJECT', type: 'Reject'),
  Proxy(name: 'DIRECT', type: 'Direct'),
  Proxy(name: 'Local', type: 'Direct'),
  Proxy(name: 'Nested', type: 'Selector'),
];
const _nodes = [
  Proxy(name: 'Start', type: 'SS'),
  Proxy(name: 'Second', type: 'Socks5'),
];
const _group = Group(
  type: GroupType.Selector,
  name: aiGuardGroupName,
  hidden: false,
  now: 'Start',
  testUrl: 'https://example.org/check',
  all: [..._nonNodes, ..._nodes],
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
  final singles = <(Proxy, String?)>[];
  final batches = <(List<Proxy>, String?)>[];
  Completer<void>? holdBatch;
  bool confirm = true;

  @override
  void build() {}

  @override
  Future<void> proxyDelayTest(Proxy proxy, [String? testUrl]) async {
    singles.add((proxy, testUrl));
    ref
        .read(delayDataSourceProvider.notifier)
        .setDelay(Delay(name: proxy.name, url: testUrl!, value: 108));
  }

  @override
  Future<void> delayTest(List<Proxy> proxies, [String? testUrl]) async {
    batches.add((proxies, testUrl));
    await holdBatch?.future;
    ref.read(delayDataSourceProvider.notifier).setDelays([
      for (final proxy in proxies)
        Delay(
          name: proxy.name,
          url: testUrl!,
          value: proxy.name == 'Start' ? -1 : -2,
        ),
    ]);
  }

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

  Future<void> open(
    WidgetTester tester, {
    Size size = const Size(1100, 860),
  }) async {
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
    await tester.ensureVisible(find.text('Change proxy'));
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

  testWidgets('testing a latency label keeps the current exit and sheet', (
    tester,
  ) async {
    await open(tester);
    final second = find.byKey(const ValueKey('ai-test-node-Second'));
    final latency = find.descendant(of: second, matching: find.text('57 ms'));
    await tester.tap(latency);
    await tester.pumpAndSettle();
    expect(proxies.singles, [(_nodes.last, _group.testUrl)]);
    expect(proxies.batches, isEmpty);
    expect(latency, findsNothing);
    expect(
      find.descendant(of: second, matching: find.text('108 ms')),
      findsOneWidget,
    );
    expect(find.byType(SelectionSheet<String>), findsOneWidget);
    expect(container.read(guardNetworkChecksProvider).aiExit, 'Start');
    expect(proxies.picks, isEmpty);
    expect((refreshes, guard.probes), (0, 0));
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    expect(proxies.picks, [(aiGuardGroupName, 'Second')]);
    expect(proxies.singles, hasLength(1));
  });

  testWidgets('test all skips built-ins and groups and shows failures', (
    tester,
  ) async {
    await open(tester);
    for (final item in _nonNodes) {
      expect(find.byKey(ValueKey('ai-test-node-${item.name}')), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('ai-test-all')));
    await tester.pumpAndSettle();
    final (nodes, url) = proxies.batches.single;
    expect(nodes, _nodes);
    expect(url, _group.testUrl);
    expect(proxies.singles, isEmpty);
    expect(proxies.picks, isEmpty);
    expect(container.read(guardNetworkChecksProvider).aiExit, 'Start');
    expect(find.byType(SelectionSheet<String>), findsOneWidget);
    for (final (node, result) in [('Start', 'Timeout'), ('Second', 'Failed')]) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey('ai-test-node-$node')),
          matching: find.text(result),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets(
    'busy buttons never select a proxy or repeat a test in a narrow sheet',
    (tester) async {
      await open(tester, size: const Size(375, 812));
      final all = find.byKey(const ValueKey('ai-test-all'));
      final allPoint = tester.getCenter(all);
      final latency = tester.getCenter(find.text('57 ms'));
      final pending = container.read(pendingDelayTestsProvider.notifier);
      final key = delayTestKey(_group.testUrl!, 'Second');
      pending.apply(acquired: [key], started: [key]);
      await tester.tapAt(latency);
      await tester.pump();
      await tester.tapAt(latency);
      await tester.tapAt(allPoint);
      expect(proxies.picks, isEmpty);
      expect(proxies.singles, isEmpty);
      expect(proxies.batches, isEmpty);
      pending.apply(finished: [key]);
      await tester.pumpAndSettle();

      final hold = proxies.holdBatch = Completer<void>();
      await tester.tap(all);
      await tester.tapAt(allPoint);
      await tester.pump();
      await tester.tapAt(allPoint);
      await tester.tapAt(latency);
      hold.complete();
      await tester.pumpAndSettle();
      expect(proxies.batches, hasLength(1));
      expect(proxies.singles, isEmpty);
      expect(proxies.picks, isEmpty);
      expect(find.byType(SelectionSheet<String>), findsOneWidget);
      expect(find.text('Failed'), findsOneWidget);
    },
  );

  testWidgets('no latency actions without usable nodes or a running core', (
    tester,
  ) async {
    await open(tester);
    final all = find.byKey(const ValueKey('ai-test-all'));
    final first = find.byKey(const ValueKey('ai-test-node-Start'));
    expect(all, findsOneWidget);
    expect(first, findsOneWidget);
    container.read(groupsProvider.notifier).value = [
      _group.copyWith(now: 'REJECT', all: _nonNodes),
    ];
    await tester.pumpAndSettle();
    expect(all, findsNothing);
    expect(first, findsNothing);
    expect(find.byType(SelectionSheet<String>), findsOneWidget);
    container.read(groupsProvider.notifier).value = [_group];
    await tester.pumpAndSettle();
    expect(all, findsOneWidget);
    container.read(runTimeProvider.notifier).value = null;
    await tester.pumpAndSettle();
    expect(all, findsNothing);
    expect(first, findsNothing);
    expect(proxies.singles, isEmpty);
    expect(proxies.batches, isEmpty);
    expect(proxies.picks, isEmpty);
  });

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
