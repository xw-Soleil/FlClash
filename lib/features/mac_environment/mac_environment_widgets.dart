import 'dart:async';
import 'dart:math' as math;

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart' show FindProcessMode;
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_service.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart' show GroupsExt;
import 'package:fl_clash/providers/providers.dart'
    show
        delayProvider,
        groupsProvider,
        patchClashConfigProvider,
        safeModeProvider;
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

part 'widgets/advanced_cards.dart';
part 'widgets/app_routes_card.dart';
part 'widgets/checklist_card.dart';
part 'widgets/diagnostics_card.dart';
part 'widgets/exits_card.dart';
part 'widgets/process_list.dart';
part 'widgets/recovery_cards.dart';
part 'widgets/service_card.dart';
part 'widgets/status_card.dart';

(Color fill, Color foreground) _toneColors(
  ColorScheme colors,
  AiGuardTone tone,
) => switch (tone) {
  AiGuardTone.protected => (colors.successContainer, colors.onSuccessContainer),
  AiGuardTone.attention => (colors.warningContainer, colors.onWarningContainer),
  AiGuardTone.leak => (colors.errorContainer, colors.onErrorContainer),
  AiGuardTone.idle => (
    SurfaceLevel.block.colorOf(colors),
    colors.onSurfaceVariant,
  ),
};

class _GuardCard extends StatelessWidget {
  const _GuardCard({this.onPressed, required this.child});

  final VoidCallback? onPressed;

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final fill = SurfaceLevel.card.colorOf(context.colorScheme);
    final shape = AppShape.all(AppCorner.lg);
    final body = Padding(padding: const EdgeInsets.all(16), child: child);
    return SurfaceScope(
      level: SurfaceLevel.card,
      child: onPressed == null
          ? DecoratedBox(
              decoration: ShapeDecoration(color: fill, shape: shape),
              child: body,
            )
          : PressSurface(
              fill: fill,
              shape: shape,
              onPressed: onPressed,
              child: body,
            ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.glyph,
    required this.title,
    this.subtitle,
    this.iconColor,
    this.minTitleHeight = 0,
    this.trailing = const [],
  });

  final Glyph glyph;
  final String title;
  final String? subtitle;
  final Color? iconColor;
  final double minTitleHeight;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final fg = iconColor ?? colors.primary;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 10,
      spacing: 12,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(minHeight: minTitleHeight),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 10,
            children: [
              GlyphIcon(glyph, size: 19, color: fg),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: AppTextStyle.headline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    if (subtitle case final sub?)
                      Text(
                        sub,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: colors.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (trailing.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: trailing,
          ),
      ],
    );
  }
}

/// A block inside a card, one tone off the card itself.
class _Block extends StatelessWidget {
  const _Block({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: SurfaceLevel.block.colorOf(context.colorScheme),
      shape: AppShape.all(AppCorner.md),
    ),
    child: SurfaceScope(
      level: SurfaceLevel.block,
      child: Padding(padding: const EdgeInsets.all(14), child: child),
    ),
  );
}

class _StatusDot extends StatelessWidget {
  const _StatusDot(this.color);
  final Color color;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: color, shape: AppShape.circle),
    child: const SizedBox.square(dimension: 8),
  );
}

class _AlertStrip extends StatelessWidget {
  const _AlertStrip({
    required this.glyph,
    required this.message,
    required this.fill,
    required this.foreground,
    this.title,
  });

  final Glyph glyph;
  final String? title;
  final String message;
  final Color fill;
  final Color foreground;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(color: fill, shape: AppShape.all(AppCorner.md)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 10,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: GlyphIcon(glyph, size: 18, color: foreground),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 2,
              children: [
                if (title case final heading?)
                  Text(
                    heading,
                    style: AppTextStyle.subheadline
                        .of(context, emphasized: true)
                        .copyWith(color: foreground),
                  ),
                Text(
                  message,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: foreground),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    this.detail,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
  final String? detail;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Text(
                title,
                style: AppTextStyle.subheadline.of(context, emphasized: true),
              ),
              Text(
                subtitle,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        if (detail case final text?)
          IconButton(
            tooltip: context.appLocalizations.details(title),
            icon: const GlyphIcon(AppGlyphs.info, size: 18),
            onPressed: () => unawaited(
              dialogs.showAlert(
                title: title,
                message: TextSpan(text: text),
              ),
            ),
          ),
        Semantics(
          label: title,
          child: Switch(value: value, onChanged: onChanged),
        ),
      ],
    );
  }
}

class _CardGrid extends StatelessWidget {
  const _CardGrid({
    required this.columns,
    required this.spacing,
    required this.children,
  });

  final int columns;
  final double spacing;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final count = math.max(1, columns);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += count) {
      final slice = children.sublist(i, math.min(i + count, children.length));
      rows.add(
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: spacing,
            children: [
              for (final child in slice) Expanded(child: child),
              for (var pad = slice.length; pad < count; pad++)
                const Expanded(child: SizedBox.shrink()),
            ],
          ),
        ),
      );
    }
    return Column(spacing: spacing, children: rows);
  }
}

String _formatClock(DateTime time) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

String _serviceStatusText(
  AppLocalizations strings,
  ServiceProbeStatus status,
) => switch (status) {
  ServiceProbeStatus.available => strings.serviceAvailable,
  ServiceProbeStatus.restricted => strings.serviceRestricted,
  ServiceProbeStatus.unavailable => strings.serviceUnavailable,
  ServiceProbeStatus.disallowedIsp => strings.serviceDisallowedIsp,
  ServiceProbeStatus.blocked => strings.serviceBlocked,
  ServiceProbeStatus.unsupportedRegion => strings.serviceUnsupportedRegion,
  ServiceProbeStatus.originalsOnly => strings.serviceOriginalsOnly,
  ServiceProbeStatus.comingSoon => strings.serviceComingSoon,
  ServiceProbeStatus.timeout => strings.timeout,
  ServiceProbeStatus.failed => strings.serviceFailed,
};
