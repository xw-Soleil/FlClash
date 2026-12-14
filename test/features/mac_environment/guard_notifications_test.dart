import 'package:fl_clash/features/mac_environment/guard_notifications.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.follow.clash/guardAlerts');
  const notifications = GuardNotifications();
  final binary =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => binary.setMockMethodCallHandler(channel, null));

  test(
    'only an explicit permission request asks macOS for authorization',
    () async {
      final calls = <MethodCall>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      expect(await notifications.requestPermission(), isTrue);
      expect(calls.single.method, 'requestPermission');
      expect(calls.single.arguments, isNull);
    },
  );

  test(
    'a post sends only its localized message and never requests permission',
    () async {
      final calls = <MethodCall>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return true;
      });
      expect(await notifications.post('AI 防护', '出口已变更'), isTrue);
      expect(calls.single.method, 'post');
      expect(calls.single.arguments, {'title': 'AI 防护', 'body': '出口已变更'});
    },
  );

  test('blank alerts never cross the channel', () async {
    var called = false;
    binary.setMockMethodCallHandler(channel, (_) async => called = true);
    expect(await notifications.post(' ', 'Network changed'), isFalse);
    expect(await notifications.post('AI protection', ''), isFalse);
    expect(called, isFalse);
  });

  test(
    'skipped, unsupported and failed calls return false without a retry',
    () async {
      Future<void> check() async {
        expect(await notifications.requestPermission(), isFalse);
        expect(
          await notifications.post('AI protection', 'Network changed'),
          isFalse,
        );
      }

      await check();
      for (final response in [false, null, 'true']) {
        binary.setMockMethodCallHandler(channel, (_) async => response);
        await check();
      }
      final calls = <String>[];
      binary.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        throw PlatformException(code: 'unavailable');
      });
      await check();
      expect(calls, ['requestPermission', 'post']);
    },
  );
}
