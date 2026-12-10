import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_prompts.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';

part 'widgets/advanced_cards.dart';
part 'widgets/checklist_card.dart';
part 'widgets/diagnostics_card.dart';
part 'widgets/exits_card.dart';
part 'widgets/recovery_cards.dart';
part 'widgets/status_card.dart';

(Color fill, Color foreground, Color accent) _toneColors(
  ColorScheme colors,
  AiGuardTone tone,
) => switch (tone) {
  AiGuardTone.protected => (
    colors.successContainer,
    colors.onSuccessContainer,
    colors.success,
  ),
  AiGuardTone.attention => (
    colors.warningContainer,
    colors.onWarningContainer,
    colors.warning,
  ),
  AiGuardTone.leak => (
    colors.errorContainer,
    colors.onErrorContainer,
    colors.error,
  ),
  AiGuardTone.idle => (
    SurfaceLevel.block.colorOf(colors),
    colors.onSurfaceVariant,
    colors.primary,
  ),
};

class _ElevatedCard extends StatelessWidget {
  const _ElevatedCard({
    required this.child,
    this.side = BorderSide.none,
    this.tint,
    this.onPressed,
  });

  final Widget child;
  final BorderSide side;
  final Color? tint;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final base = SurfaceLevel.card.colorOf(colors);
    final surface = tint == null ? base : Color.alphaBlend(tint!, base);
    final shape = AppShape.all(AppCorner.xl);
    final shadows = dark
        ? const [
            BoxShadow(
              color: Color(0x66000000),
              offset: Offset(0, 1),
              blurRadius: 2,
            ),
            BoxShadow(
              color: Color(0x70000000),
              offset: Offset(0, 10),
              blurRadius: 24,
              spreadRadius: -6,
            ),
          ]
        : const [
            BoxShadow(
              color: Color(0x0D000000),
              offset: Offset(0, 1),
              blurRadius: 2,
            ),
            BoxShadow(
              color: Color(0x14000000),
              offset: Offset(0, 8),
              blurRadius: 22,
              spreadRadius: -6,
            ),
          ];
    final padded = Padding(padding: const EdgeInsets.all(20), child: child);
    final content = onPressed == null
        ? padded
        : PressSurface(
            fill: Colors.transparent,
            shape: shape,
            onPressed: onPressed,
            childFills: true,
            child: padded,
          );
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surface,
        shape: side == BorderSide.none ? shape : shape.copyWith(side: side),
        shadows: shadows,
      ),
      child: content,
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.glyph,
    required this.title,
    this.subtitle,
    this.iconFill,
    this.iconColor,
    this.trailing = const [],
  });

  final Glyph glyph;
  final String title;
  final String? subtitle;
  final Color? iconFill;
  final Color? iconColor;
  final List<Widget> trailing;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final fill = iconFill ?? SurfaceLevel.block.colorOf(colors);
    final fg = iconColor ?? colors.primary;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 10,
      spacing: 12,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 10,
          children: [
            DecoratedBox(
              decoration: ShapeDecoration(
                color: fill,
                shape: AppShape.all(AppCorner.sm),
              ),
              child: SizedBox.square(
                dimension: 32,
                child: Center(child: GlyphIcon(glyph, size: 18, color: fg)),
              ),
            ),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: AppTextStyle.headline.of(context, emphasized: true),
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
  const _Block({required this.child, this.padding = const EdgeInsets.all(14)});

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: ShapeDecoration(
      color: SurfaceLevel.block.colorOf(context.colorScheme),
      shape: AppShape.all(AppCorner.lg),
    ),
    child: Padding(padding: padding, child: child),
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
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String subtitle;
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
        Switch(value: value, onChanged: onChanged),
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
