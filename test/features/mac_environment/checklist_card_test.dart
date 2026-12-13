import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/test_app.dart';

const _routes =
    '198.51.100.1 → utun13 · 198.51.100.2 → utun15 · '
    '198.51.100.3 → utun16 · 198.51.100.4 → utun17';

const _status = AiGuardStatus(
  tone: AiGuardTone.attention,
  exit: GuardExitState.found,
  enabled: true,
  network: GuardNetworkChecks(tun: false, ipv6Off: false),
  dnsOwner: GuardDnsOwner.mixed,
  chromeFollowsSystem: false,
  checks: [
    GuardCheck(GuardCheckId.timezone, GuardCheckStatus.ok, actual: 'UTC'),
    GuardCheck(GuardCheckId.ipv6, GuardCheckStatus.warning),
    GuardCheck(GuardCheckId.language, GuardCheckStatus.ok, actual: 'en-GB'),
    GuardCheck(GuardCheckId.tun, GuardCheckStatus.warning),
    GuardCheck(GuardCheckId.dns, GuardCheckStatus.error, actual: _routes),
  ],
);

void main() {
  final calls = <String>[];
  Future<void> mount(
    WidgetTester tester,
    double width, {
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 1200);
    addTearDown(tester.view.reset);
    calls.clear();
    await tester.pumpWidget(
      TestApp(
        child: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: SingleChildScrollView(
            child: GuardChecklistCard(
              state: const MacEnvironmentState(),
              status: _status,
              running: true,
              writable: true,
              onEnableTun: () => calls.add('tun'),
              onDisableIpv6: () => calls.add('ipv6'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('wide checks pair by severity and the odd action spans the row', (
    tester,
  ) async {
    await mount(tester, 960);
    final dns = tester.getCenter(find.text('DNS'));
    final ipv6 = tester.getCenter(find.text('Core IPv6'));
    expect(ipv6.dx, greaterThan(dns.dx));
    expect(ipv6.dy, closeTo(dns.dy, 1));
    expect(tester.getCenter(find.text('TUN')).dy, greaterThan(dns.dy));
    expect(tester.getCenter(find.text('Turn on')).dx, greaterThan(ipv6.dx));
    await tester.tap(find.text('Turn on'));
    await tester.tap(find.text('Turn off'));
    expect(calls, ['tun', 'ipv6']);
    expect(find.text('Time zone'), findsNothing);
    await tester.tap(find.text('Expand'));
    await tester.pumpAndSettle();
    final timezone = tester.getCenter(find.text('Time zone'));
    final language = tester.getCenter(find.text('Language'));
    expect(timezone.dy, closeTo(language.dy, 1));
    expect(timezone.dx, lessThan(language.dx));
    await tester.tap(find.text('Collapse'));
    await tester.pumpAndSettle();
    expect(find.text('Language'), findsNothing);
    expect(find.text(_routes), findsOneWidget);
  });

  testWidgets('small windows and enlarged text stack complete warnings', (
    tester,
  ) async {
    for (final (width, scale) in [(370.0, 1.0), (960.0, 1.5), (370.0, 2.0)]) {
      await mount(tester, width, scale: scale);
      final routes = tester.getRect(find.text(_routes));
      final ipv6 = tester.getRect(find.text('Core IPv6'));
      expect(ipv6.top, greaterThan(routes.bottom));
      expect(ipv6.left, tester.getTopLeft(find.text('DNS')).dx);
      expect(tester.widget<Text>(find.text(_routes)).maxLines, isNull);
      await tester.tap(find.text('Turn off'));
      expect(calls, ['ipv6']);
      expect(tester.takeException(), isNull);
    }
  });
}
