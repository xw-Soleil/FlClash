import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/profiles/profiles.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

class _Imports extends ProfilesAction {
  final links = <String>[];

  @override
  Future<void> addProfileFromLink(
    String link, {
    String? label,
    String ageSecretKey = '',
  }) async => links.add(link);

  @override
  Future<void> addProfilesFromLinks(List<String> links) async =>
      this.links.addAll(links);
}

void main() {
  Future<_Imports> mount(
    WidgetTester tester, {
    bool empty = false,
    bool picker = false,
    double width = 920,
  }) async {
    final size = Size(width, 760);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final imports = _Imports();
    final profiles = [
      if (!empty) ...[
        Profile.normal(url: 'https://example.com/existing').copyWith(
          subscriptionInfo: const SubscriptionInfo(download: 12, total: 48),
        ),
        Profile.normal(label: 'Local file'),
      ],
    ];
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles(profiles)),
        profilesActionProvider.overrideWith(() => imports),
        currentProfileIdProvider.overrideWithBuild(
          (_, _) => profiles.firstOrNull?.id,
        ),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: ProfilesView(picker: picker)),
      ),
    );
    await tester.pumpAndSettle();
    return imports;
  }

  for (final empty in [true, false]) {
    testWidgets('direct import reuses batch validation with empty=$empty', (
      tester,
    ) async {
      final imports = await mount(tester, empty: empty);
      final strings = currentAppLocalizations;
      await tester.tap(find.text(strings.importSubscription));
      await tester.pumpAndSettle();
      expect(find.text(strings.importFromLink), findsOneWidget);
      await tester.tap(find.byTooltip(strings.batchImport));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        'https://example.com/new\nhttps://example.com/existing',
      );
      await tester.pump();
      await tester.tap(find.text(strings.submit));
      await tester.pumpAndSettle();
      expect(imports.links, [
        'https://example.com/new',
        if (empty) 'https://example.com/existing',
      ]);
    });
  }

  testWidgets('desktop keeps refresh, sort and the other import methods', (
    tester,
  ) async {
    await mount(tester);
    final strings = currentAppLocalizations;
    expect(find.byTooltip(strings.update), findsOneWidget);
    await tester.tap(find.byGlyph(AppGlyphs.more));
    await tester.pumpAndSettle();
    for (final label in [
      strings.profilesSort,
      strings.file,
      strings.qrcode,
      strings.customProfile,
    ]) {
      expect(find.text(label), findsOneWidget);
    }
  });

  testWidgets('only the active subscription shows usage and quick edit', (
    tester,
  ) async {
    await mount(tester);
    final strings = currentAppLocalizations;
    final edit = find.widgetWithText(TonalButton, strings.edit);
    expect(find.text('25%'), findsOneWidget);
    expect(tester.widget<TonalButton>(edit).onPressed, isNotNull);
    final container = globalState.container;
    final active = container.read(currentProfileProvider)!;
    container.read(updatingKeysProvider.notifier).start(active.updatingKey);
    await tester.pump();
    expect(tester.widget<TonalButton>(edit).onPressed, isNull);
    await tester.tap(find.text('Local file'));
    await tester.pump();
    expect(find.text('25%'), findsNothing);
    expect(edit, findsNothing);
  });

  testWidgets('compact view keeps the original menu', (tester) async {
    await mount(tester, width: 380);
    final strings = currentAppLocalizations;
    expect(find.text(strings.importSubscription), findsNothing);
    await tester.tap(find.byTooltip(strings.addProfile));
    await tester.pumpAndSettle();
    expect(find.text(strings.link), findsOneWidget);
    expect(find.text(strings.file), findsOneWidget);
  });

  testWidgets('the picker stays focused on selection', (tester) async {
    await mount(tester, picker: true);
    expect(find.text(currentAppLocalizations.importSubscription), findsNothing);
    expect(find.byType(ProfileItem), findsNWidgets(2));
    expect(find.text('25%'), findsNothing);
  });
}
