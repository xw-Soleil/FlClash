import 'package:collection/collection.dart';
import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/connection/tracker_app.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

import 'tracker_app_well.dart';
import 'tracker_clock.dart';
import 'tracker_menu.dart';
import 'tracker_selection.dart';
import 'tracker_texts.dart';

List<PopupMenuItem> trackerInfoMenuItems(
  BuildContext context,
  TrackerInfo trackerInfo, {
  ValueChanged<TrackerInfo>? onClose,
}) {
  final appLocalizations = context.appLocalizations;
  final metadata = trackerInfo.metadata;
  final destination = trackerEndpointText(
    metadata.destinationIP,
    metadata.destinationPort,
  );
  final menuActions = TrackerMenuScope.of(context);
  final close = onClose ?? menuActions?.close;
  final onlyApp = menuActions?.onlyApp;
  final hideHost = menuActions?.hideHost;
  // The row that opened the menu can leave the list before its sheet opens.
  final formHost = Navigator.of(context).overlay!.context;
  return [
    if (close != null && trackerInfo.isActive)
      PopupMenuItem(
        glyph: AppGlyphs.block,
        label: appLocalizations.closeConnection,
        danger: true,
        onPressed: () => close(trackerInfo),
      ),
    if (metadata.host.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyHost,
        trackerCopyText(trackerInfo),
        section: const PopupMenuSection(),
      ),
    if (metadata.host.isEmpty && destination.isNotEmpty)
      copyMenuItem(
        appLocalizations.copyDestination,
        trackerCopyText(trackerInfo),
        section: const PopupMenuSection(),
      ),
    if (onlyApp != null && metadata.process.isNotEmpty)
      PopupMenuItem(
        glyph: AppGlyphs.filter,
        label: appLocalizations.onlyThisApp,
        section: const PopupMenuSection(),
        onPressed: () => onlyApp(trackerInfo),
      ),
    if (hideHost != null && trackerInfo.title.isNotEmpty)
      PopupMenuItem(
        glyph: AppGlyphs.eyeOff,
        label: appLocalizations.hideThisHost,
        section: onlyApp == null || metadata.process.isEmpty
            ? const PopupMenuSection()
            : null,
        onPressed: () => hideHost(trackerInfo),
      ),
    if (rsFeature && metadata.mitm)
      PopupMenuItem(
        glyph: AppGlyphs.eye,
        label: appLocalizations.viewHttp,
        section: const PopupMenuSection(),
        onPressed: () => showTrackerInfoDetail(
          formHost,
          trackerInfo,
          appLocalizations.details(appLocalizations.connection),
          opensRequests: true,
        ),
      ),
  ];
}

class TrackerInfoItem extends StatelessWidget {
  final TrackerInfo trackerInfo;
  final ValueChanged<TrackerInfo>? onClose;
  final String detailTitle;

  /// With its latest traffic, which [traffic] tells of.
  final ValueGetter<TrackerInfo>? latest;
  final Listenable? traffic;

  const TrackerInfoItem({
    super.key,
    required this.trackerInfo,
    this.onClose,
    required this.detailTitle,
    this.latest,
    this.traffic,
  });

  @override
  Widget build(BuildContext context) {
    final selection = context
        .dependOnInheritedWidgetOfExactType<TrackerSelection>();
    if (selection == null) {
      return _buildRow(context, selected: false);
    }
    return TrackerSelected(
      id: trackerInfo.id,
      builder: (context, selected) => _buildRow(
        context,
        selected: selected,
        desktop: true,
        columns: selection.showColumns,
      ),
    );
  }

  Widget _buildRow(
    BuildContext context, {
    required bool selected,
    bool desktop = false,
    bool columns = false,
  }) {
    final colorScheme = context.colorScheme;
    final metadata = trackerInfo.metadata;
    final secondary = colorScheme.onSurfaceVariant;
    final failure = trackerInfo.failure;
    final title = Text(
      trackerCopyText(trackerInfo),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.subheadline.of(context),
    );
    final raw = trackerInfo.chains.lastOrNull ?? '';
    final policy = desktop ? _policyLabel(context, raw) : raw;
    final process = desktop
        ? trackerApp(metadata).name
        : metadata.process.trim();
    final labels = trackerLabels(context, trackerInfo);
    final icon = TrackerAppWell(
      trackerInfo: trackerInfo,
      size: desktop ? 32 : 40,
      forRequest: desktop,
    );
    final activity = switch ((traffic, latest)) {
      (final traffic?, final latest?) => ListenableBuilder(
        listenable: traffic,
        builder: (context, _) {
          final trackerInfo = latest();
          return MemoBuilder(
            inputs: [trackerInfo],
            builder: (_) => TrackerTraffic(trackerInfo: trackerInfo),
          );
        },
      ),
      _ => TrackerTraffic(trackerInfo: trackerInfo),
    };
    void open() =>
        openTrackerInfo(context, latest?.call() ?? trackerInfo, detailTitle);
    final row = columns
        ? DecorationListItem(
            isSelected: selected,
            minHeight: 46,
            minVerticalPadding: 6,
            contentPadding: RequestColumns.insets,
            title: DefaultTextStyle(
              style: AppTextStyle.footnote
                  .of(context)
                  .toTabular
                  .copyWith(color: secondary),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: RequestColumns(
                icon: icon,
                destination: labels.isEmpty
                    ? title
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          title,
                          RecordLabelLine(underTitle: true, labels: labels),
                        ],
                      ),
                source: Text(process.isEmpty ? '—' : process),
                policy: policy.isEmpty
                    ? const Text('—')
                    : RecordLabel(label: policy),
                duration: TrackerLifetime(
                  trackerInfo: trackerInfo,
                  builder: (time) => Text(time),
                ),
                traffic: activity,
              ),
            ),
            onPressed: open,
          )
        : DecorationListItem(
            isSelected: selected,
            leading: icon,
            horizontalTitleGap: desktop ? 10 : null,
            title: title,
            subtitle: DefaultTextStyle.merge(
              style: AppTextStyle.caption1
                  .of(context)
                  .toTabular
                  .copyWith(color: secondary),
              child: failure != null
                  ? RecordLabelLine(labels: labels, underTitle: true)
                  : TrackerLifetime(
                      trackerInfo: trackerInfo,
                      builder: (lifetime) => RecordLabelLine(
                        underTitle: true,
                        labels: [
                          if (policy.isNotEmpty) RecordLabel(label: policy),
                          RecordLabel(label: lifetime),
                          ...labels,
                          if (desktop && process.isNotEmpty)
                            Text(
                              process,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                        ],
                      ),
                    ),
            ),
            trailing: activity,
            onPressed: open,
          );
    return ContextMenuRegion(
      menuBuilder: (context) => trackerInfoMenuItems(
        context,
        latest?.call() ?? trackerInfo,
        onClose: onClose,
      ),
      child: selected ? RecordSelectedRow(child: row) : row,
    );
  }
}

String _policyLabel(BuildContext context, String name) {
  final labels = context.appLocalizations;
  switch (name) {
    case aiGuardGroupName:
      return labels.macEnvAiExit;
    case 'DIRECT':
      return labels.direct;
    case 'REJECT':
      return labels.macEnvRouteRejected;
    default:
      final match = emojiPattern.matchAsPrefix(name);
      if (match == null) return name;
      final text = name.substring(match.end).trimLeft();
      return text.isEmpty ? name : text;
  }
}

class RequestColumns extends StatelessWidget {
  const RequestColumns({
    super.key,
    required this.icon,
    required this.destination,
    required this.source,
    required this.policy,
    required this.duration,
    required this.traffic,
  });

  static const insets = EdgeInsets.symmetric(horizontal: 14);
  final Widget icon;
  final Widget destination;
  final Widget source;
  final Widget policy;
  final Widget duration;
  final Widget traffic;

  static Widget header(BuildContext context) {
    final labels = context.appLocalizations;
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.listInsets.margin,
        vertical: 4,
      ),
      child: Padding(
        padding: insets,
        child: DefaultTextStyle(
          style: AppTextStyle.caption1
              .of(context, emphasized: true)
              .copyWith(color: context.colorScheme.onSurfaceVariant),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          child: RequestColumns(
            icon: const SizedBox(width: 32),
            destination: Text(labels.destination),
            source: Text(labels.process),
            policy: Text(labels.strategy),
            duration: Text(labels.duration),
            traffic: Text(labels.traffic),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      spacing: 10,
      children: [
        icon,
        Expanded(flex: 21, child: destination),
        Expanded(flex: 10, child: source),
        Expanded(
          flex: 11,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: policy,
          ),
        ),
        SizedBox(
          width: 68,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: duration,
          ),
        ),
        SizedBox(
          width: 78,
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            child: traffic,
          ),
        ),
      ],
    );
  }
}

class TrackerTraffic extends StatelessWidget {
  final TrackerInfo trackerInfo;

  const TrackerTraffic({super.key, required this.trackerInfo});

  @override
  Widget build(BuildContext context) {
    final colorScheme = context.colorScheme;
    final secondary = colorScheme.onSurfaceVariant;
    final total = (trackerInfo.upload + trackerInfo.download).traffic.show;
    final active = trackerInfo.isActive;
    return PlainTextLines(spacing: 2, [
      (
        text: active ? trackerSpeedText(trackerInfo) : total,
        style: AppTextStyle.footnote
            .of(context, emphasized: active)
            .toTabular
            .copyWith(color: active ? colorScheme.onSurface : secondary),
      ),
      if (active)
        (
          text: total,
          style: AppTextStyle.caption2
              .of(context)
              .toTabular
              .copyWith(color: secondary),
        ),
    ]);
  }
}
