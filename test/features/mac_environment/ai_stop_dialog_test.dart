import 'package:fl_clash/features/mac_environment/ai_stop_guard.dart';
import 'package:fl_clash/features/mac_environment/widgets/ai_stop_dialog.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  const app = (
    label: 'Example app',
    path: '/Applications/Example.app/Contents/MacOS/Example',
    pid: 234,
    uid: 501,
    started: 'Sat Dec 12 16:55:12 2026',
    owned: true,
    helper: false,
  );
  const risk = AiStopRisk(apps: [app], hosts: ['example.ai', 'api.example.ai']);

  Future<void> host(WidgetTester tester) =>
      tester.pumpWidget(const TestApp(child: SizedBox.shrink()));

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).last);
    await tester.pumpAndSettle();
  }

  testWidgets('no navigator keeps the proxy running', (tester) async {
    expect(await showAiStopDialog(risk), AiStopDecision.keep);
  });

  testWidgets('names, PIDs, paths and active hosts can be selected', (
    tester,
  ) async {
    await host(tester);
    final result = showAiStopDialog(risk);
    await tester.pumpAndSettle();
    expect(find.text('AI apps are still running'), findsOneWidget);
    for (final text in [
      app.label,
      app.path,
      'PID 234',
      'example.ai  ·  api.example.ai',
    ]) {
      expect(
        find.descendant(
          of: find.byType(SelectionArea),
          matching: find.text(text),
        ),
        findsOneWidget,
      );
    }
    await tap(tester, 'Check again');
    expect(await result, AiStopDecision.retry);
  });

  testWidgets('scan failure does not claim apps were detected', (tester) async {
    await host(tester);
    final result = showAiStopDialog(const AiStopRisk(unknown: true));
    await tester.pumpAndSettle();
    expect(find.textContaining('Unable to confirm'), findsOneWidget);
    expect(find.text('AI apps are still running'), findsNothing);
    await tap(tester, 'Keep proxy running');
    expect(await result, AiStopDecision.keep);
  });

  testWidgets('dismissing the first prompt never authorizes a stop', (
    tester,
  ) async {
    await host(tester);
    final result = showAiStopDialog(risk);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    expect(await result, AiStopDecision.keep);
    final next = showAiStopDialog(risk);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Stop protection'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Stop anyway…'), findsNothing);
    expect(await next, AiStopDecision.keep);
  });

  testWidgets('Enter, Escape and cancel do not confirm the second prompt', (
    tester,
  ) async {
    await host(tester);
    final result = showAiStopDialog(risk);
    await tester.pumpAndSettle();
    await tap(tester, 'Stop anyway…');
    expect(find.text('Stop protection'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Stop protection'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Stop protection'), findsNothing);
    expect(await result, AiStopDecision.keep);
    final next = showAiStopDialog(risk);
    await tester.pumpAndSettle();
    await tap(tester, 'Stop anyway…');
    await tap(tester, 'Keep proxy running');
    expect(await next, AiStopDecision.keep);
  });

  testWidgets('only confirming both prompts permits stopping', (tester) async {
    await host(tester);
    final result = showAiStopDialog(const AiStopRisk(hosts: ['example.ai']));
    await tester.pumpAndSettle();
    expect(find.text('example.ai'), findsOneWidget);
    expect(find.text('Stop protection'), findsNothing);
    await tap(tester, 'Stop anyway…');
    await tap(tester, 'Stop protection');
    expect(await result, AiStopDecision.override);
  });

  testWidgets('short windows keep buttons visible as app details scroll', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 480);
    addTearDown(tester.view.reset);
    await host(tester);
    final result = showAiStopDialog(
      AiStopRisk(apps: List.filled(20, app), hosts: const ['example.ai']),
    );
    await tester.pumpAndSettle();
    expect(find.text('example.ai').hitTestable(), findsNothing);
    await tester.ensureVisible(find.text('example.ai'));
    await tester.pumpAndSettle();
    expect(find.text('example.ai').hitTestable(), findsOneWidget);
    await tap(tester, 'Keep proxy running');
    expect(await result, AiStopDecision.keep);
  });
}
