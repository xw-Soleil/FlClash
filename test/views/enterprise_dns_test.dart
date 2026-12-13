import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/app.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:fl_clash/views/config/enterprise_dns.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/test_app.dart';

void main() {
  const enabled = EnterpriseDns(
    enabled: true,
    domains: ['corp.example'],
    servers: ['10.0.0.53'],
    interfaceName: 'utun7',
  );

  Future<ProviderContainer> open(
    WidgetTester tester, {
    required Future<Set<String>> Function() interfaces,
    EnterpriseDns initial = const EnterpriseDns(),
  }) async {
    const size = Size(1100, 1000);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = ProviderContainer(
      overrides: [
        viewSizeProvider.overrideWithBuild((_, _) => size),
        patchClashConfigProvider.overrideWithBuild(
          (_, _) => PatchClashConfig(enterpriseDns: initial),
        ),
      ],
    );
    addTearDown(container.dispose);
    container.listen(patchClashConfigProvider, (_, _) {});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(
          child: Center(child: EnterpriseDnsItem(interfaces: interfaces)),
        ),
      ),
    );
    await tester.tap(find.text('Enterprise DNS'));
    await tester.pumpAndSettle();
    return container;
  }

  Finder field(String title) => find.descendant(
    of: find.widgetWithText(FormRow, title),
    matching: find.byType(TextFormField),
  );
  Finder save() => find.widgetWithText(TextButton, 'Save');

  testWidgets('validates, saves only on confirmation and normalizes entries', (
    tester,
  ) async {
    final container = await open(tester, interfaces: () async => {'utun7'});
    EnterpriseDns saved() =>
        container.read(patchClashConfigProvider).enterpriseDns;
    expect(saved().enabled, isFalse);
    await tester.tap(find.text('Status'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Internal domains'), 'api.openai.com');
    await tester.tap(save());
    await tester.pumpAndSettle();
    expect(find.text('AI protection reserves this domain.'), findsOneWidget);
    expect(saved().enabled, isFalse);
    await tester.enterText(
      field('Internal domains'),
      'CORP.example, corp.example',
    );
    await tester.enterText(field('Private DNS servers'), '10.0.0.53');
    await tester.tap(find.text('Interface name'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('utun7'));
    await tester.pumpAndSettle();
    await tester.tap(save());
    await tester.pumpAndSettle();
    expect(saved(), enabled);
  });

  testWidgets(
    'can turn off an existing configuration if interface enumeration fails',
    (tester) async {
      final container = await open(
        tester,
        initial: enabled,
        interfaces: () async => throw const FormatException(),
      );
      expect(find.textContaining('Choose a connected IPv4'), findsOneWidget);
      await tester.tap(find.text('Status'));
      await tester.pumpAndSettle();
      await tester.tap(save());
      await tester.pumpAndSettle();
      expect(
        container.read(patchClashConfigProvider).enterpriseDns,
        enabled.copyWith(enabled: false),
      );
    },
  );
}
