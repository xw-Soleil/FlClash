import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/proxies/list.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'tab.dart';

class ProxiesView extends ConsumerStatefulWidget {
  const ProxiesView({super.key, this.picker = false});

  /// Leaves the bar only its search and delay test, for picking a proxy from a
  /// sheet.
  final bool picker;

  @override
  ConsumerState<ProxiesView> createState() => _ProxiesViewState();
}

class _ProxiesViewState extends ConsumerState<ProxiesView> {
  final GlobalKey<ProxiesTabViewState> _proxiesTabKey = GlobalKey();

  // The same instance on every build, so the bar changing with the current
  // group or its delay test leaves the page alone.
  late final _tabView = ProxiesTabView(key: _proxiesTabKey);
  bool _isTab = false;

  void _updateStyle(
    ProxiesStyleProps Function(ProxiesStyleProps state) update,
  ) {
    ref.read(proxiesStyleSettingProvider.notifier).update(update);
  }

  String _sortLabel(ProxiesSortType type) {
    final strings = context.appLocalizations;
    return switch (type) {
      ProxiesSortType.none => strings.defaultText,
      ProxiesSortType.delay => strings.delay,
      ProxiesSortType.name => strings.name,
    };
  }

  void _setSort(ProxiesSortType type) =>
      _updateStyle((state) => state.copyWith(sortType: type));

  void _setSingleColumn(bool single) =>
      _updateStyle((state) => state.copyWith(singleColumnGroups: single));

  void _setHideTimeouts(bool hide) =>
      _updateStyle((state) => state.copyWith(hideTimeoutProxies: hide));

  Widget _buildFilters(ProxiesStyleProps style) {
    final strings = context.appLocalizations;
    final labelStyle = AppTextStyle.subheadline.of(context).toLighter;
    return Padding(
      padding: context.listInsets.page(bottom: 4),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 4,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 12,
              children: [
                Text(strings.sort, style: labelStyle),
                Flexible(
                  child: SegmentedControl(
                    size: TonalButtonSize.section,
                    segments: [
                      for (final type in ProxiesSortType.values)
                        (type, _sortLabel(type)),
                    ],
                    value: style.sortType,
                    onChanged: _setSort,
                  ),
                ),
              ],
            ),
            MergeSemantics(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 8,
                children: [
                  Flexible(
                    child: Text(strings.hideTimeoutProxies, style: labelStyle),
                  ),
                  Switch(
                    value: style.hideTimeoutProxies,
                    onChanged: _setHideTimeouts,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<PopupMenuItem> _buildMenuItems(
    BuildContext context,
    ProxiesStyleProps style, {
    required bool inlineFilters,
  }) {
    final appLocalizations = context.appLocalizations;
    return [
      _optionsMenuItem(
        glyph: AppGlyphs.appsList,
        label: appLocalizations.style,
        section: const PopupMenuSection(),
        options: ProxiesType.values,
        value: style.type,
        textOf: (type) => type.label,
        onSelected: (type) =>
            _updateStyle((state) => state.copyWith(type: type)),
      ),
      if (style.type == ProxiesType.list && !ViewScope.isMobileOf(context))
        _optionsMenuItem(
          glyph: AppGlyphs.dashboard,
          label: appLocalizations.proxyGroupColumns,
          options: const [true, false],
          value: style.singleColumnGroups,
          textOf: (single) => single
              ? appLocalizations.proxyGroupsSingle
              : appLocalizations.proxyGroupsAuto,
          onSelected: _setSingleColumn,
        ),
      if (!inlineFilters)
        _optionsMenuItem(
          glyph: AppGlyphs.sort,
          label: appLocalizations.sort,
          options: ProxiesSortType.values,
          value: style.sortType,
          textOf: _sortLabel,
          onSelected: _setSort,
        ),
      _optionsMenuItem(
        glyph: AppGlyphs.dashboard,
        label: appLocalizations.layout,
        options: ProxiesLayout.values,
        value: style.layout,
        textOf: (layout) => switch (layout) {
          ProxiesLayout.tight => appLocalizations.tight,
          ProxiesLayout.standard => appLocalizations.standard,
          ProxiesLayout.loose => appLocalizations.loose,
        },
        onSelected: (layout) =>
            _updateStyle((state) => state.copyWith(layout: layout)),
      ),
      _optionsMenuItem(
        glyph: AppGlyphs.textSize,
        label: appLocalizations.size,
        options: ProxyCardType.values,
        value: style.cardType,
        textOf: (type) => type.label,
        onSelected: (type) =>
            _updateStyle((state) => state.copyWith(cardType: type)),
      ),
      if (style.type == ProxiesType.list)
        _optionsMenuItem(
          glyph: AppGlyphs.iconTile,
          label: appLocalizations.iconStyle,
          options: ProxiesIconStyle.values,
          value: style.iconStyle,
          textOf: (iconStyle) => switch (iconStyle) {
            ProxiesIconStyle.filled => appLocalizations.iconStyleFilled,
            ProxiesIconStyle.plain => appLocalizations.iconStylePlain,
            ProxiesIconStyle.hidden => appLocalizations.iconStyleHidden,
          },
          onSelected: (iconStyle) =>
              _updateStyle((state) => state.copyWith(iconStyle: iconStyle)),
        ),
      if (!inlineFilters)
        PopupMenuItem(
          glyph: AppGlyphs.eyeOff,
          label: appLocalizations.hideTimeoutProxies,
          checked: style.hideTimeoutProxies,
          section: const PopupMenuSection(),
          onPressed: () => _setHideTimeouts(!style.hideTimeoutProxies),
        ),
    ];
  }

  IconButtonData? _buildPrimaryAction() {
    if (!_isTab) {
      return null;
    }
    final isDelayTesting = ref.watch(currentGroupDelayTestingProvider);
    return IconButtonData(
      glyph: AppGlyphs.bolt,
      onPressed: () {
        _proxiesTabKey.currentState?.delayTestCurrentGroup();
      },
      tooltip: context.appLocalizations.delayTest,
      isLoading: isDelayTesting,
    );
  }

  void _onSearch(String value) {
    ref.read(queryProvider(QueryTag.proxies).notifier).value = value;
  }

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      proxiesStyleSettingProvider.select(
        (state) => state.type == ProxiesType.tab,
      ),
      (prev, next) {
        if (prev != next) {
          setState(() {
            _isTab = next;
          });
        }
      },
      fireImmediately: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final style = ref.watch(proxiesStyleSettingProvider);
    final isLoading = ref.watch(loadingProvider(LoadingTag.proxies));
    final picker = widget.picker;
    final inlineFilters =
        !picker &&
        !isCompactBar(context, ViewScope.isMobileOf(context)) &&
        ref.watch(
          currentGroupsStateProvider.select((state) => state.value.isNotEmpty),
        );
    final primaryAction = _buildPrimaryAction();
    return Scaffold(
      isLoading: isLoading,
      resizeToAvoidBottomInset: false,
      primaryAction: primaryAction,
      searchActions: [?primaryAction],
      iconActions: [
        if (_isTab && !picker)
          IconButtonData(
            glyph: AppGlyphs.locate,
            onPressed: () {
              _proxiesTabKey.currentState?.scrollToGroupSelected();
            },
            tooltip: context.appLocalizations.scrollToSelected,
          ),
      ],
      menuItems: picker
          ? const []
          : _buildMenuItems(context, style, inlineFilters: inlineFilters),
      header: inlineFilters ? _buildFilters(style) : null,
      title: context.appLocalizations.proxies,
      searchState: AppBarSearchState(onSearch: _onSearch),
      body: switch (style.type) {
        ProxiesType.tab => _tabView,
        ProxiesType.list => const ProxiesListView(),
      },
    );
  }
}

PopupMenuItem _optionsMenuItem<T>({
  required Glyph glyph,
  required String label,
  required List<T> options,
  required T value,
  required String Function(T option) textOf,
  required ValueSetter<T> onSelected,
  PopupMenuSection? section,
}) {
  return PopupMenuItem(
    glyph: glyph,
    label: label,
    section: section,
    subItems: [
      for (final option in options)
        PopupMenuItem(
          label: textOf(option),
          checked: option == value,
          onPressed: () => onSelected(option),
        ),
    ],
  );
}
