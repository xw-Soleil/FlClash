part of '../mac_environment_widgets.dart';

class AiAppRoutesCard extends StatelessWidget {
  const AiAppRoutesCard({
    super.key,
    required this.state,
    required this.sample,
    required this.running,
    required this.onRefresh,
  });

  final MacEnvironmentState state;
  final AiRouteSample? sample;
  final bool running;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final current = sample;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 12,
      children: [
        RunningAiGuardCard(
          state: state,
          onScanNow: onRefresh,
          showProcessOption: true,
        ),
        _RouteList(
          title: strings.macEnvAiRoutes,
          hint: strings.macEnvSampleHint,
          items: current?.items ?? const [],
          time: current?.sampledAt,
          empty: !running
              ? strings.macEnvProxyInactive
              : current?.error != null
              ? strings.macEnvSampleFailed
              : current?.sampled == true
              ? strings.macEnvNoAiTraffic
              : strings.servicePending,
        ),
        if (current != null && current.otherAppItems.isNotEmpty)
          _RouteList(
            title: strings.macEnvOtherRoutes,
            hint: strings.macEnvOtherRoutesHint,
            items: current.otherAppItems,
            empty: strings.noData,
          ),
      ],
    );
  }
}

(String, Color) _kindLabel(BuildContext context, AiRouteKind kind) {
  final strings = context.appLocalizations;
  final colors = context.colorScheme;
  return switch (kind) {
    AiRouteKind.proxy => (strings.macEnvRouteProxy, colors.success),
    AiRouteKind.direct => (strings.macEnvRouteDirect, colors.error),
    AiRouteKind.rejected => (strings.macEnvRouteRejected, colors.warning),
    AiRouteKind.unknown => (
      strings.macEnvRouteUnknown,
      colors.onSurfaceVariant,
    ),
  };
}

class _RouteList extends StatefulWidget {
  const _RouteList({
    required this.title,
    required this.hint,
    required this.items,
    required this.empty,
    this.time,
  });

  final String title;
  final String hint;
  final List<AiRouteItem> items;
  final String empty;
  final DateTime? time;

  @override
  State<_RouteList> createState() => _RouteListState();
}

typedef _RouteKey = ({
  String process,
  String? iconPath,
  String host,
  AiRouteKind kind,
  String chain,
  String rule,
});

class _RouteListState extends State<_RouteList> {
  AiRouteKind? _kind;
  int _limit = 40;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final counts = <AiRouteKind, int>{};
    final rows = <_RouteKey, int>{};
    for (final item in widget.items) {
      counts[item.kind] = (counts[item.kind] ?? 0) + 1;
      final chain = item.chain.reversed
          .map(
            (name) => switch (name) {
              aiGuardGroupName => strings.macEnvAiExit,
              _ => name,
            },
          )
          .join(' → ');
      final key = (
        process: item.process,
        iconPath: item.iconPath,
        host: item.host,
        kind: item.kind,
        chain: chain,
        rule: item.rule,
      );
      rows[key] = (rows[key] ?? 0) + 1;
    }
    final selected = counts.containsKey(_kind) ? _kind : null;
    final entries =
        rows.entries
            .where((row) => selected == null || selected == row.key.kind)
            .toList()
          ..sort((a, b) {
            final apps = a.key.process.compareTo(b.key.process);
            return apps != 0 ? apps : a.key.host.compareTo(b.key.host);
          });
    return _GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.connections,
            title: widget.title,
            subtitle: widget.hint,
            trailing: [
              if (widget.time case final time?)
                Text(
                  strings.macEnvCheckedAt(_formatClock(time)),
                  style: AppTextStyle.footnote
                      .of(context)
                      .toTabular
                      .copyWith(color: context.colorScheme.onSurfaceVariant),
                ),
            ],
          ),
          if (widget.items.isEmpty)
            _Block(
              child: Text(
                widget.empty,
                style: AppTextStyle.subheadline.of(context),
              ),
            )
          else ...[
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final kind in <AiRouteKind?>[null, ...AiRouteKind.values])
                  if (kind == null || counts.containsKey(kind))
                    Chip(
                      label: kind == null
                          ? '${strings.connectionsAll}  ${widget.items.length}'
                          : '${_kindLabel(context, kind).$1}  ${counts[kind]}',
                      selected: selected == kind,
                      onPressed: () => setState(() {
                        _kind = kind;
                        _limit = 40;
                      }),
                    ),
              ],
            ),
            for (final entry in entries.take(_limit)) ...[
              const Divider(height: 1),
              _RouteRow(route: entry.key, count: entry.value),
            ],
            if (entries.length > _limit)
              TonalButton(
                size: TonalButtonSize.compact,
                label: strings.more,
                onPressed: () => setState(() => _limit += 40),
              ),
          ],
        ],
      ),
    );
  }
}

class _RouteRow extends StatelessWidget {
  const _RouteRow({required this.route, required this.count});

  final _RouteKey route;
  final int count;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final (:process, :iconPath, :host, :kind, :chain, :rule) = route;
    final (label, color) = _kindLabel(context, kind);
    final title = AppTextStyle.subheadline.of(context, emphasized: true);
    final detail = AppTextStyle.footnote
        .of(context)
        .copyWith(color: colors.onSurfaceVariant);
    final fallback = SizedBox.square(
      dimension: 32,
      child: Center(
        child: GlyphIcon(
          process.isEmpty ? AppGlyphs.proxies : AppGlyphs.iconTile,
          color: colors.onSurfaceVariant,
          size: 18,
        ),
      ),
    );
    final path = iconPath;
    final source = Row(
      spacing: 10,
      children: [
        if (path == null)
          fallback
        else
          Tooltip(
            message: path,
            child: OwnPackageIcon(
              packageName: path,
              size: 32,
              builder: (_, icon) => icon ?? fallback,
            ),
          ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              Text(
                process.isEmpty ? strings.macEnvUnknownSource : process,
                style: title,
              ),
              Text(host.isEmpty ? strings.unknown : host, style: detail),
            ],
          ),
        ),
      ],
    );
    final pathInfo = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 3,
      children: [
        Text(chain.isEmpty ? label : chain, style: title),
        if (rule.isNotEmpty) Text('${strings.rule} · $rule', style: detail),
      ],
    );
    final result = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        _StatusDot(color),
        Text(label, style: detail.copyWith(color: color)),
        Text('× $count', style: detail.toTabular),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <
            600 * MediaQuery.textScalerOf(context).scale(1)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [source, pathInfo, result],
          );
        }
        return Row(
          spacing: 16,
          children: [
            Expanded(flex: 4, child: source),
            Expanded(flex: 5, child: pathInfo),
            result,
          ],
        );
      },
    );
  }
}
