import 'dart:io';

import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:fl_clash/features/mac_environment/mac_service.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.follow.clash.environment');
  final binary =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<MethodCall> calls;
  late String status;
  late bool deny;

  setUp(() {
    calls = [];
    status = 'disabled';
    deny = false;
    binary.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'status') return status;
      if (deny) throw PlatformException(code: 'denied');
      if (call.method == 'apply') return status;
      if (call.method == 'register') status = 'pending';
      if (call.method == 'unregister') status = 'disabled';
      return null;
    });
  });
  tearDown(() => binary.setMockMethodCallHandler(channel, null));

  test('only time zone operations reach the daemon in journal order', () async {
    status = 'enabled';
    for (final batch in [
      <String, Object?>{},
      {
        'timezone': 'Asia/Tokyo',
        'dns:Wi-Fi': ['192.0.2.10'],
      },
      {'networkTime': true},
      {
        'chromePolicy': ['ja'],
      },
    ]) {
      expect(await MacEnvironmentService.tryApply(batch), isFalse);
    }
    for (final batch in [
      {'timezone': '../etc'},
      {'autoTimezone': 'true'},
    ]) {
      await expectLater(
        MacEnvironmentService.tryApply(batch),
        throwsA(isA<MessageException>()),
      );
    }
    expect(calls, isEmpty);
    for (final batch in [
      {'autoTimezone': false, 'timezone': 'Asia/Tokyo'},
      {'timezone': 'Europe/London', 'autoTimezone': null},
      {'autoTimezone': true},
      {'timezone': 'America/Los_Angeles'},
    ]) {
      expect(await MacEnvironmentService.tryApply(batch), isTrue);
    }
    expect(calls.map((c) => c.arguments), [
      {'zone': 'Asia/Tokyo', 'automatic': 2, 'automaticFirst': true},
      {'zone': 'Europe/London', 'automatic': 1, 'automaticFirst': false},
      {'zone': null, 'automatic': 3, 'automaticFirst': true},
      {'zone': 'America/Los_Angeles', 'automatic': 0, 'automaticFirst': false},
    ]);
  });

  test(
    'inactive service uses the prompt, ambiguous writes never replay',
    () async {
      final prompts = <String>[];
      final adapter = ProcessMacSettingsAdapter(
        isMacOS: true,
        applyWithService: MacEnvironmentService.tryApply,
        runner: (executable, args, {input}) async {
          prompts.add(executable);
          return ProcessResult(1, 0, '', '');
        },
        detach: (executable, args) async => prompts.add(executable),
      );
      for (final value in ['disabled', 'pending', 'unsigned', 'unsupported']) {
        status = value;
        await adapter.write('autoTimezone', true);
      }
      expect(prompts, List.filled(4, '/usr/bin/osascript'));
      prompts.clear();
      status = 'enabled';
      await adapter.writeManyDetached({'autoTimezone': false});
      await adapter.write('autoTimezone', null);
      status = 'disconnected';
      await expectLater(
        adapter.write('autoTimezone', true),
        throwsA(isA<MessageException>()),
      );
      deny = true;
      await expectLater(
        adapter.writeManyDetached({'autoTimezone': true}),
        throwsA(isA<MessageException>()),
      );
      expect(prompts, isEmpty);
    },
  );

  Future<void> mount(WidgetTester tester, {bool safe = false}) async {
    await tester.pumpWidget(
      TestApp(
        locale: const Locale('en'),
        overrides: [safeModeProvider.overrideWithValue(safe)],
        child: Consumer(
          builder: (_, ref, _) => Center(
            child: GuardServiceCard(writable: !ref.watch(safeModeProvider)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('safe mode never contacts the system service', (tester) async {
    await mount(tester, safe: true);
    expect(find.text('Register service'), findsNothing);
    expect(calls, isEmpty);
  });

  testWidgets('ad hoc builds explain why registration is unavailable', (
    tester,
  ) async {
    status = 'unsigned';
    await mount(tester);
    expect(find.textContaining('Developer ID'), findsOneWidget);
    expect(find.text('Register service'), findsNothing);
    expect(calls.map((c) => c.method), ['status']);
  });

  testWidgets(
    'approval and removal reflect macOS state and recover from errors',
    (tester) async {
      await mount(tester);
      expect(calls.map((c) => c.method), ['status']);
      deny = true;
      await tap(tester, 'Register service');
      expect(find.textContaining('could not complete'), findsOneWidget);
      deny = false;
      await tap(tester, 'Register service');
      expect(find.textContaining('Login Items'), findsOneWidget);
      await tap(tester, 'Settings');
      status = 'enabled';
      await tap(tester, 'Re-verify');
      expect(find.textContaining('Connected.'), findsOneWidget);
      await tap(tester, 'Remove');
      expect(find.text('Register service'), findsOneWidget);
      expect(calls.where((c) => c.method != 'status').map((c) => c.method), [
        'register',
        'register',
        'settings',
        'unregister',
      ]);
    },
  );
}
