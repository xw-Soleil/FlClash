import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/proxies/proxies.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../helpers/glyph_finders.dart';
import '../../helpers/test_app.dart';
import '../../helpers/test_profiles.dart';

void main() {
  Future<ProviderContainer> mount(
    WidgetTester tester, {
    bool picker = false,
    double width = 980,
  }) async {
    final size = Size(width, 720);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final profile = Profile.normal().copyWith(currentGroupName: 'Demo');
    const groups = [
      Group(
        name: 'Demo',
        hidden: false,
        type: GroupType.Selector,
        all: [Proxy(name: 'A', type: 'Direct')],
      ),
    ];
    final container = ProviderContainer(
      overrides: [
        profilesProvider.overrideWith(() => TestProfiles([profile])),
        currentProfileIdProvider.overrideWithBuild((_, _) => profile.id),
        groupsProvider.overrideWithValue(groups),
      ],
    );
    addTearDown(container.dispose);
    globalState.container = container;
    container.read(viewSizeProvider.notifier).value = size;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: TestApp(child: ProxiesView(picker: picker)),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('sort and timeout controls follow both proxy layouts', (
    tester,
  ) async {
    final container = await mount(tester);
    final strings = currentAppLocalizations;
    final style = container.read(proxiesStyleSettingProvider.notifier);
    await tester.tap(find.text(strings.delay));
    await tester.pumpAndSettle();
    expect(
      container.read(proxiesStyleSettingProvider).sortType,
      ProxiesSortType.delay,
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(
      container.read(proxiesStyleSettingProvider).hideTimeoutProxies,
      isTrue,
    );
    style.update((s) => s.copyWith(type: ProxiesType.tab));
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    await tester.tap(find.text(strings.name));
    await tester.pumpAndSettle();
    expect(
      container.read(proxiesStyleSettingProvider).sortType,
      ProxiesSortType.name,
    );
    await tester.tap(find.text(strings.defaultText));
    await tester.pumpAndSettle();
    expect(
      container.read(proxiesStyleSettingProvider).sortType,
      ProxiesSortType.none,
    );
  });

  testWidgets(
    'the group layout is saved independently of card density and tab mode',
    (tester) async {
      final container = await mount(tester);
      final strings = currentAppLocalizations;
      final style = container.read(proxiesStyleSettingProvider.notifier);
      expect(ProxiesStyleProps.fromJson({}).singleColumnGroups, isTrue);
      expect(find.text(strings.proxyGroupsAuto), findsNothing);
      expect(find.text(strings.proxyGroupsSingle), findsNothing);
      await tester.tap(find.byGlyph(AppGlyphs.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.proxyGroupColumns));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.proxyGroupsAuto));
      await tester.pumpAndSettle();
      final saved = container.read(proxiesStyleSettingProvider);
      expect(saved.singleColumnGroups, isFalse);
      expect(ProxiesStyleProps.fromJson(saved.toJson()), saved);
      expect(saved.layout, ProxiesLayout.standard);
      style.update((s) => s.copyWith(type: ProxiesType.tab));
      await tester.pumpAndSettle();
      expect(find.text(strings.proxyGroupsSingle), findsNothing);
      style.update((s) => s.copyWith(type: ProxiesType.list));
      await tester.pumpAndSettle();
      expect(find.text(strings.proxyGroupsAuto), findsNothing);
      expect(find.text(strings.proxyGroupsSingle), findsNothing);
      await tester.tap(find.byGlyph(AppGlyphs.more));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.proxyGroupColumns));
      await tester.pumpAndSettle();
      await tester.tap(find.text(strings.proxyGroupsSingle));
      await tester.pumpAndSettle();
      expect(
        container.read(proxiesStyleSettingProvider).singleColumnGroups,
        isTrue,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('compact view keeps both filters in the menu', (tester) async {
    await mount(tester, width: 390);
    final strings = currentAppLocalizations;
    expect(find.text(strings.hideTimeoutProxies), findsNothing);
    await tester.tap(find.byGlyph(AppGlyphs.more));
    await tester.pumpAndSettle();
    expect(find.text(strings.hideTimeoutProxies), findsOneWidget);
    expect(find.text(strings.sort), findsOneWidget);
  });

  testWidgets('the proxy picker does not expose style preferences', (
    tester,
  ) async {
    await mount(tester, picker: true);
    expect(find.text(currentAppLocalizations.hideTimeoutProxies), findsNothing);
    expect(find.byType(SegmentedControl<ProxiesSortType>), findsNothing);
  });
}
