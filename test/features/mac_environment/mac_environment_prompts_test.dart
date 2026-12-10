import 'dart:async';

import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  const claude = EnvironmentProfile(
    countryCode: 'US',
    timezone: 'America/Los_Angeles',
    language: 'en-US',
    city: 'Irvine',
    exitIp: '198.51.100.42',
    source: 'Claude',
  );
  const change = (
    fromTimezone: 'Asia/Shanghai',
    toTimezone: 'America/Los_Angeles',
    fromLanguage: 'en-US',
    toLanguage: 'en-US',
  );

  Future<void> mount(WidgetTester tester) async {
    await tester.pumpWidget(const TestApp(child: SizedBox.expand()));
    await tester.pumpAndSettle();
  }

  testWidgets('the change dialog names the exit, each move and how it is '
      'undone, and answers with the button pressed', (tester) async {
    await mount(tester);
    for (final (button, expected) in [('Change', true), ('Not Now', false)]) {
      bool? answer;
      unawaited(
        showGuardChangeDialog(
          exit: claude,
          change: change,
          detail: ('Chrome', 'policy'),
        ).then((value) => answer = value),
      );
      await tester.pumpAndSettle();
      for (final text in [
        'Change the system time zone and language?',
        'Based on: Claude exit · 198.51.100.42 · US (Irvine)',
        'Time zone',
        'Asia/Shanghai',
        '→',
        'America/Los_Angeles',
        'Language',
        'en-US',
        'Chrome',
        'policy',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(
        find.textContaining('Everything is restored when the proxy stops'),
        findsOneWidget,
      );
      expect(find.textContaining('No AI exit found'), findsNothing);
      await tester.tap(find.text(button));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(answer, expected);
    }
  });

  testWidgets('an exit no AI service reported is called general, with a '
      'caution; a dismissed dialog is a refusal', (tester) async {
    await mount(tester);
    bool? answer;
    unawaited(
      const GuardPrompts()
          .confirmChange(
            const EnvironmentProfile(
              countryCode: 'US',
              timezone: 'America/Chicago',
              language: 'en-US',
              exitIp: '198.51.100.7',
              source: 'Outbound',
            ),
            (
              fromTimezone: null,
              toTimezone: 'America/Chicago',
              fromLanguage: null,
              toLanguage: 'en-US',
            ),
          )
          .then((value) => answer = value),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Based on: General exit · 198.51.100.7 · US'),
      findsOneWidget,
    );
    expect(find.textContaining('No AI exit found'), findsOneWidget);
    expect(find.text('America/Chicago'), findsOneWidget);
    expect(find.text('→'), findsNothing);
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(answer, false);
  });

  testWidgets('the restore dialog says why, what moved back and which apps '
      'to reopen', (tester) async {
    await mount(tester);
    const back = (
      fromTimezone: 'America/Los_Angeles',
      toTimezone: 'Asia/Shanghai',
      fromLanguage: 'en-US',
      toLanguage: 'zh-Hans',
    );
    for (final (cause, reason) in [
      (GuardRestoreCause.proxyStopped, 'The proxy stopped'),
      (GuardRestoreCause.guardOff, 'AI Protection is off'),
      (GuardRestoreCause.leftover, 'The last session quit before restoring'),
      (GuardRestoreCause.manual, null),
    ]) {
      unawaited(const GuardPrompts().restored(cause, back, ['Claude']));
      await tester.pumpAndSettle();
      expect(find.text('System settings restored'), findsOneWidget);
      for (final text in [
        'America/Los_Angeles',
        'Asia/Shanghai',
        'en-US',
        'zh-Hans',
      ]) {
        expect(find.text(text), findsOneWidget, reason: text);
      }
      expect(find.text('→'), findsNWidgets(2));
      expect(find.textContaining('Claude still running'), findsOneWidget);
      if (reason != null) {
        expect(find.textContaining(reason), findsOneWidget);
      } else {
        expect(find.textContaining('are back to'), findsNothing);
      }
      expect(find.text('Cancel'), findsNothing);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    }
  });
}
