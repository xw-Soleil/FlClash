import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_editor.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_chain_summary.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  final first = AiChainRef(profileId: 1, name: 'Shared', fingerprint: 'a' * 64);
  final next = AiChainRef(profileId: 1, name: 'Second', fingerprint: 'b' * 64);
  final exit = AiChainRef(profileId: 2, name: 'Shared', fingerprint: 'c' * 64);
  final chain = AiChain(fronts: [first, next], exit: exit);
  final nodes = [
    AiChainNode(ref: first, profileLabel: 'North', type: 'ss'),
    AiChainNode(ref: next, profileLabel: 'North', type: 'ss'),
    AiChainNode(ref: exit, profileLabel: 'West', type: 'http'),
  ];
  final saves = <AiChain?>[];
  setUp(saves.clear);

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester, {
    AiChain? initial,
    Future<List<AiChainNode>> Function()? load,
    Future<void> Function(AiChain?)? save,
    bool running = true,
    bool guarded = true,
  }) async {
    const size = Size(960, 860);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      TestApp(
        overrides: [viewSizeProvider.overrideWithBuild((_, _) => size)],
        child: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showAiChainEditor(
                context,
                initial: initial,
                guarded: guarded,
                running: running,
                load: load ?? () => Future.value(nodes),
                save: save ?? (chain) async => saves.add(chain),
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tap(tester, 'Open');
  }

  testWidgets(
    'orders entries and keeps identically named exits from another source',
    (tester) async {
      await open(tester);
      await tap(tester, 'Save');
      expect(find.textContaining('Select at least one entry'), findsOneWidget);
      await tap(tester, 'Add entry proxy');
      expect(find.text('Shared'), findsNWidgets(2));
      await tester.tap(find.text('North · ss').first);
      await tester.pumpAndSettle();
      expect(find.text('1 · Shared'), findsOneWidget);
      await tap(tester, 'Add entry proxy');
      expect(find.text('Shared'), findsOneWidget);
      await tap(tester, 'Second');
      await tap(tester, 'Choose exit proxy');
      expect(find.text('Shared'), findsOneWidget);
      expect(find.text('Second'), findsNothing);
      await tap(tester, 'Shared');
      await tap(tester, 'Save');
      expect(saves, isEmpty);
      expect(find.text('Enable the AI proxy chain?'), findsOneWidget);
      await tap(tester, 'Cancel');
      expect(saves, isEmpty);
      await tap(tester, 'Save');
      await tap(tester, 'Confirm');
      expect(saves.single!.fronts, [first, next]);
      expect(saves.single!.exit, exit);
      expect(find.byType(FormPage), findsNothing);
    },
  );

  testWidgets(
    'inactive protection shows scope, probing, and controller notice',
    (tester) async {
      await open(tester, guarded: false);
      expect(find.textContaining('AI protection is off'), findsOneWidget);
      expect(
        find.textContaining('www.gstatic.com/generate_204'),
        findsOneWidget,
      );
      expect(find.textContaining('external controller'), findsOneWidget);
      expect(saves, isEmpty);
    },
  );

  testWidgets(
    'missing exit stays invalid until rebound and failed saves can be retried',
    (tester) async {
      final old = AiChainRef(
        profileId: 2,
        name: exit.name,
        fingerprint: 'd' * 64,
      );
      var attempts = 0;
      await open(
        tester,
        initial: AiChain(fronts: [first], exit: old),
        save: (value) async {
          if (++attempts == 1) throw const FormatException('sensitive failure');
          saves.add(value);
        },
      );
      expect(find.textContaining('Node changed'), findsOneWidget);
      await tap(tester, 'Save');
      expect(attempts, 0);
      await tap(tester, 'Shared');
      await tap(tester, 'Shared');
      await tap(tester, 'Save');
      expect(find.textContaining('Could not apply this chain'), findsOneWidget);
      expect(find.textContaining('sensitive failure'), findsNothing);
      await tap(tester, 'Save');
      expect(saves.single!.exit, exit);
    },
  );

  testWidgets('disabling an unavailable chain needs confirmation', (
    tester,
  ) async {
    await open(
      tester,
      initial: chain,
      load: () async => throw const FormatException(),
    );
    expect(find.text('Could not load subscription nodes.'), findsOneWidget);
    await tap(tester, 'Proxy chain');
    await tap(tester, 'Save');
    await tap(tester, 'Cancel');
    expect(saves, isEmpty);
    await tap(tester, 'Save');
    await tap(tester, 'Confirm');
    expect(saves, [null]);
  });

  testWidgets(
    'empty subscriptions and stopped core never save an incomplete chain',
    (tester) async {
      await open(tester, load: () async => []);
      expect(find.textContaining('No other eligible nodes'), findsOneWidget);
      await tap(tester, 'Save');
      expect(saves, isEmpty);
      await tap(tester, 'Cancel');
      await open(
        tester,
        initial: chain,
        running: false,
        load: () async => fail('offline'),
      );
      expect(find.text('Start the proxy to switch nodes'), findsOneWidget);
      await tap(tester, 'Proxy chain');
      await tap(tester, 'Save');
      await tap(tester, 'Confirm');
      expect(saves, [null]);
    },
  );

  testWidgets(
    'summary follows the confirmed entry, hides hidden labels, and distinguishes pending from blocked',
    (tester) async {
      var edits = 0;
      Future<void> render(
        int? index, {
        bool pending = false,
        bool unavailable = false,
        bool tunMissing = false,
      }) async {
        await tester.pumpWidget(
          TestApp(
            child: Center(
              child: SizedBox(
                width: 260,
                child: AiChainSummary(
                  chain: chain,
                  labels: const {1: 'North', 2: 'https://private.example/key'},
                  running: true,
                  guarded: true,
                  pending: pending,
                  unavailable: unavailable,
                  tunMissing: tunMissing,
                  activeIndex: index,
                  onEdit: () => edits++,
                ),
              ),
            ),
          ),
        );
      }

      await render(1);
      expect(
        find.textContaining('Entry proxy · Second · North'),
        findsOneWidget,
      );
      expect(find.textContaining('Fixed exit · Shared · #2'), findsOneWidget);
      expect(find.textContaining('private.example'), findsNothing);
      await tester.tap(find.text('AI proxy chain'));
      expect(edits, 1);
      await render(null, pending: true);
      expect(find.textContaining('Could not confirm'), findsOneWidget);
      expect(find.textContaining('AI requests blocked'), findsNothing);
      await render(null);
      expect(find.textContaining('AI requests blocked'), findsOneWidget);
      expect(find.textContaining('Node changed'), findsNothing);
      await render(null, unavailable: true);
      expect(find.textContaining('Node changed'), findsOneWidget);
      expect(find.textContaining('AI requests blocked'), findsOneWidget);
      expect(find.text('In use'), findsNothing);
      await render(1, tunMissing: true);
      expect(find.textContaining('TUN is inactive'), findsOneWidget);
      expect(find.textContaining('AI requests blocked'), findsNothing);
      expect(find.text('In use'), findsNothing);
    },
  );
}
