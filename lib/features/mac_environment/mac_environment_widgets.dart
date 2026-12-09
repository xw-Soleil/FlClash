import 'dart:math' as math;

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/providers/routed_probe.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/shapes/shapes.dart';

enum AiGuardTone { protected, attention, leak, idle }

AiGuardTone resolveAiGuardTone({
  required MacEnvironmentState state,
  required EnvironmentVerification verification,
}) {
  final observation = state.observation;
  if (observation?.hasDirectLeak ?? false) return AiGuardTone.leak;
  final snapshot = state.snapshot;
  final detected = state.detectedExitProfile;
  final tzMatch = detected == null
      ? null
      : snapshot?.timezoneCheck(detected.timezone).matches;
  final countryMatch = snapshot
      ?.exitCheck(verification.exit?.countryCode)
      .matches;
  final mismatch =
      tzMatch == false || (tzMatch == null && countryMatch == false);
  final traceFailed =
      observation != null &&
      observation.proxyRunning &&
      observation.traces.values.any((t) => !t.ok);
  if (state.error != null ||
      (observation?.hasIpDrift ?? false) ||
      state.conflictProxyApps.isNotEmpty ||
      mismatch ||
      traceFailed) {
    return AiGuardTone.attention;
  }
  if (tzMatch == true || snapshot?.targetTimezone != null) {
    return AiGuardTone.protected;
  }
  return AiGuardTone.idle;
}

String _formatProfileLocation(EnvironmentProfile profile) =>
    profile.city != null && profile.city!.isNotEmpty
    ? '${profile.countryCode} (${profile.city})'
    : profile.countryCode;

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
    this.backdropColor,
  });

  final Widget child;
  final BorderSide side;
  final Color? tint;
  final Color? backdropColor;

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
    final content = Padding(padding: const EdgeInsets.all(20), child: child);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: surface,
        shape: side == BorderSide.none ? shape : shape.copyWith(side: side),
        shadows: shadows,
      ),
      child: backdropColor == null
          ? content
          : ClipPath(
              clipper: ShapeBorderClipper(
                shape: shape,
                textDirection: Directionality.of(context),
              ),
              child: Stack(
                children: [
                  PositionedDirectional(
                    end: -28,
                    top: -28,
                    child: IgnorePointer(
                      child: CustomPaint(
                        size: const Size.square(148),
                        painter: _CookiePainter(backdropColor!),
                      ),
                    ),
                  ),
                  content,
                ],
              ),
            ),
    );
  }
}

class _CookiePainter extends CustomPainter {
  const _CookiePainter(this.color);
  final Color color;

  static final Path _unitPath = MaterialShapes.cookie12Sided.toPath();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width, size.height);
    canvas.drawPath(_unitPath, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_CookiePainter oldDelegate) => oldDelegate.color != color;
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

class AiGuardHeroCard extends StatelessWidget {
  const AiGuardHeroCard({
    super.key,
    required this.state,
    required this.verification,
    required this.writable,
    required this.onSyncToExit,
    required this.onRecheck,
    required this.onOpenBrowser,
    required this.onOpenCleanIp,
  });

  final MacEnvironmentState state;
  final EnvironmentVerification verification;
  final bool writable;
  final ValueChanged<EnvironmentProfile> onSyncToExit;
  final VoidCallback onRecheck;
  final VoidCallback onOpenBrowser;
  final VoidCallback onOpenCleanIp;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final tone = resolveAiGuardTone(state: state, verification: verification);
    final (badgeFill, badgeFg, accent) = _toneColors(colors, tone);
    final snapshot = state.snapshot;
    final values = snapshot?.values ?? const {};
    final region = snapshot?.targetRegion;
    final detected = state.detectedExitProfile;
    final exit = verification.exit;
    final tzMatch = detected == null
        ? null
        : snapshot?.timezoneCheck(detected.timezone).matches;
    final countryMatch = snapshot?.exitCheck(exit?.countryCode).matches;
    final observation = state.observation;
    final routes = observation?.routeSample;

    final (heroGlyph, headline) = switch (tone) {
      AiGuardTone.protected => (
        AppGlyphs.verified,
        strings.macEnvStatusProtected,
      ),
      AiGuardTone.attention => (
        AppGlyphs.warning,
        strings.macEnvStatusAttention,
      ),
      AiGuardTone.leak => (AppGlyphs.error, strings.macEnvStatusLeak),
      AiGuardTone.idle => (AppGlyphs.lock, strings.macEnvStatusIdle),
    };

    final checkedAt = observation?.checkedAt;
    final subtitleParts = [
      if (detected != null)
        '${_formatProfileLocation(detected)} · ${detected.timezone}'
      else if (region != null)
        '${region.label(strings)} (${region.code})'
      else if (snapshot?.targetCountryCode case final code?)
        '$code · ${snapshot?.targetTimezone ?? ''}',
      if (checkedAt != null)
        strings.macEnvCheckedAt(_formatClock(checkedAt))
      else if (detected == null && region == null)
        strings.macEnvExitMatchTitle,
    ];

    final exitChip = tzMatch != null
        ? (
            tzMatch ? strings.macEnvTzMatched : strings.macEnvTzMismatch,
            tzMatch ? colors.successContainer : colors.warningContainer,
            tzMatch ? colors.onSuccessContainer : colors.onWarningContainer,
          )
        : countryMatch != null
        ? (
            countryMatch ? strings.macEnvMatch : strings.macEnvMismatch,
            countryMatch ? colors.successContainer : colors.errorContainer,
            countryMatch ? colors.onSuccessContainer : colors.onErrorContainer,
          )
        : null;

    final exitValue = detected != null && detected.exitIp != null
        ? '${detected.countryCode} · ${detected.exitIp}'
        : exit == null
        ? strings.servicePending
        : '${exit.countryCode} · ${exit.ip}';
    final exitCaptionParts = [
      if (detected?.city case final city? when city.isNotEmpty) city,
      if (detected?.source case final src? when src.isNotEmpty) src,
    ];
    final exitCaption = exitCaptionParts.isNotEmpty
        ? exitCaptionParts.join(' · ')
        : region == null
        ? strings.none
        : '${strings.macEnvPreset}: ${region.code}';

    final metrics = [
      _MetricTileData(
        label: strings.outboundIp,
        value: exitValue,
        caption: exitCaption,
        chipLabel: exitChip?.$1,
        chipFill: exitChip?.$2,
        chipFg: exitChip?.$3,
      ),
      _MetricTileData(
        label: strings.macEnvTimezone,
        value: snapshot?.currentTimezone ?? strings.unknown,
        caption: tzMatch == false && detected != null
            ? '${strings.outboundExit}: ${detected.timezone}'
            : '${strings.macEnvAutoZone}: ${switch (values['autoTimezone']) {
                true => strings.enabled,
                false => strings.disabled,
                _ => strings.unknown,
              }}',
        chipLabel: tzMatch == false ? strings.macEnvTzMismatch : null,
        chipFill: colors.warningContainer,
        chipFg: colors.onWarningContainer,
      ),
      _MetricTileData(
        label: strings.language,
        value: snapshot?.currentLanguage ?? strings.unknown,
        caption:
            '${strings.macEnvLocale}: ${values['locale']?.toString() ?? strings.unknown}',
      ),
      _MetricTileData(
        label: strings.macEnvAiRoutes,
        value: routes == null || !routes.sampled
            ? strings.servicePending
            : '${strings.macEnvRouteProxy} ${routes.proxyCount} · ${strings.macEnvRouteDirect} ${routes.directCount}',
        caption: routes == null || !routes.sampled
            ? strings.macEnvProxyInactive
            : routes.total == 0
            ? strings.macEnvNoAiTraffic
            : '${strings.macEnvRouteRejected} ${routes.rejectedCount}',
        highlightError: routes?.hasDirectLeak ?? false,
        chipLabel: (routes?.hasDirectLeak ?? false)
            ? strings.macEnvRouteDirect
            : null,
        chipFill: colors.errorContainer,
        chipFg: colors.onErrorContainer,
      ),
    ];

    return _ElevatedCard(
      side: tone == AiGuardTone.idle
          ? BorderSide.none
          : BorderSide(color: accent.withValues(alpha: 0.35), width: 1.5),
      backdropColor: accent.withValues(alpha: 0.1),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 16,
            runSpacing: 12,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 14,
                children: [
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: badgeFill,
                      shape: AppShape.all(AppCorner.md),
                    ),
                    child: SizedBox.square(
                      dimension: 48,
                      child: Center(
                        child: GlyphIcon(
                          heroGlyph,
                          size: 24,
                          fill: 1,
                          color: badgeFg,
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      spacing: 3,
                      children: [
                        Text(
                          headline,
                          style: AppTextStyle.title3.of(
                            context,
                            emphasized: true,
                          ),
                        ),
                        Text(
                          subtitleParts.join(' · '),
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (tzMatch == false && detected != null)
                    FilledButton.icon(
                      onPressed: writable && !state.busy
                          ? () => onSyncToExit(detected)
                          : null,
                      icon: const GlyphIcon(AppGlyphs.bolt, size: 16, fill: 1),
                      label: Text(strings.macEnvSyncToExit),
                    ),
                  TonalButton(
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.refresh,
                    label: strings.macEnvRecheck,
                    onPressed: state.busy ? null : onRecheck,
                  ),
                  TonalButton(
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.proxies,
                    label: strings.macEnvBrowser,
                    onPressed: state.busy ? null : onOpenBrowser,
                  ),
                  TonalButton(
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.openExternal,
                    label: strings.macEnvCleanIp,
                    onPressed: state.busy ? null : onOpenCleanIp,
                  ),
                ],
              ),
            ],
          ),
          if (state.error case final error?)
            _AlertStrip(
              glyph: AppGlyphs.error,
              title: strings.error,
              message: error,
              fill: colors.errorContainer,
              foreground: colors.onErrorContainer,
            ),
          if (state.conflictProxyApps.isNotEmpty)
            _AlertStrip(
              glyph: AppGlyphs.warning,
              title: strings.macEnvConflictsTitle,
              message: strings.macEnvConflictsDesc(
                state.conflictProxyApps.join(', '),
              ),
              fill: colors.warningContainer,
              foreground: colors.onWarningContainer,
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 700 ? 4 : 2;
              return _CardGrid(
                columns: cols,
                spacing: 10,
                children: [
                  for (final metric in metrics) _MetricTile(data: metric),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _MetricTileData {
  const _MetricTileData({
    required this.label,
    required this.value,
    required this.caption,
    this.chipLabel,
    this.chipFill,
    this.chipFg,
    this.highlightError = false,
  });

  final String label;
  final String value;
  final String caption;
  final String? chipLabel;
  final Color? chipFill;
  final Color? chipFg;
  final bool highlightError;
}

class _MetricTile extends StatelessWidget {
  const _MetricTile({required this.data});
  final _MetricTileData data;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final fill = data.highlightError
        ? colors.errorContainer.withValues(alpha: 0.55)
        : SurfaceLevel.block.colorOf(colors);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fill,
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  data.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
                if (data.chipLabel case final chip?)
                  TonalChip(
                    label: chip,
                    color: data.chipFill ?? colors.primaryContainer,
                    foregroundColor: data.chipFg ?? colors.onPrimaryContainer,
                  ),
              ],
            ),
            Text(
              data.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.subheadline
                  .of(context, emphasized: true)
                  .toTabular,
            ),
            Text(
              data.caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class ExitIpMatchCard extends StatelessWidget {
  const ExitIpMatchCard({
    super.key,
    required this.state,
    required this.writable,
    required this.onSyncToExit,
    required this.onRestoreAll,
    required this.onToggleAutoMatch,
    required this.onToggleAutoRestore,
    required this.onChangeChromeMode,
    required this.onSelectProfile,
  });

  final MacEnvironmentState state;
  final bool writable;
  final ValueChanged<EnvironmentProfile> onSyncToExit;
  final VoidCallback onRestoreAll;
  final ValueChanged<bool> onToggleAutoMatch;
  final ValueChanged<bool> onToggleAutoRestore;
  final ValueChanged<ChromeLanguageMode> onChangeChromeMode;
  final ValueChanged<String?> onSelectProfile;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final snapshot = state.snapshot;
    final detected = state.detectedExitProfile;
    final tzMatch = detected == null
        ? null
        : snapshot?.timezoneCheck(detected.timezone).matches;
    final prefs = state.prefs;
    final currentTz = snapshot?.currentTimezone ?? strings.unknown;
    final currentLang = snapshot?.currentLanguage ?? strings.unknown;
    final currentLocale =
        snapshot?.values['locale']?.toString() ?? strings.unknown;

    final detectedPanel = DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(colors),
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  strings.macEnvDetectedExit,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
                if (detected?.source case final src? when src.isNotEmpty)
                  TonalChip(
                    label: src,
                    color: SurfaceLevel.inset.colorOf(colors),
                    foregroundColor: colors.onSurface,
                  ),
                if (detected != null)
                  TonalChip(
                    label: _formatProfileLocation(detected),
                    color: colors.primaryContainer,
                    foregroundColor: colors.onPrimaryContainer,
                  ),
              ],
            ),
            if (state.resolvingExitGeo && detected == null)
              Row(
                spacing: 10,
                children: [
                  ActivityIndicator(size: 16, semanticLabel: strings.loading),
                  Expanded(
                    child: Text(
                      strings.macEnvResolvingExit,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                  ),
                ],
              )
            else if (detected == null)
              Text(
                strings.macEnvNoExitHint,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              )
            else ...[
              Text(
                detected.timezone,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.headline
                    .of(context, emphasized: true)
                    .toTabular,
              ),
              Text(
                [
                  detected.language,
                  detected.locale,
                  if (detected.exitIp case final ip? when ip.isNotEmpty) ip,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .toTabular
                    .copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );

    final systemPanel = DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(colors),
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  strings.macEnvCurrentSystem,
                  style: AppTextStyle.caption1
                      .of(context, emphasized: true)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
                if (tzMatch != null)
                  TonalChip(
                    label: tzMatch
                        ? strings.macEnvTzMatched
                        : strings.macEnvTzMismatch,
                    color: tzMatch
                        ? colors.successContainer
                        : colors.warningContainer,
                    foregroundColor: tzMatch
                        ? colors.onSuccessContainer
                        : colors.onWarningContainer,
                  ),
              ],
            ),
            Text(
              currentTz,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.headline
                  .of(context, emphasized: true)
                  .toTabular,
            ),
            Text(
              '$currentLang · $currentLocale',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .toTabular
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );

    return _ElevatedCard(
      side: tzMatch == false
          ? BorderSide(
              color: colors.warning.withValues(alpha: 0.45),
              width: 1.5,
            )
          : BorderSide.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          _SectionHeader(
            glyph: tzMatch == true ? AppGlyphs.verified : AppGlyphs.target,
            title: strings.macEnvExitMatchTitle,
            subtitle: strings.macEnvExitMatchDesc,
            iconFill: tzMatch == true
                ? colors.successContainer
                : tzMatch == false
                ? colors.warningContainer
                : null,
            iconColor: tzMatch == true
                ? colors.onSuccessContainer
                : tzMatch == false
                ? colors.onWarningContainer
                : null,
            trailing: [
              if (detected != null && tzMatch == true)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.refresh,
                  label: strings.macEnvSyncToExit,
                  onPressed: writable && !state.busy
                      ? () => onSyncToExit(detected)
                      : null,
                )
              else
                FilledButton.icon(
                  onPressed: writable && !state.busy && detected != null
                      ? () => onSyncToExit(detected)
                      : null,
                  icon: const GlyphIcon(AppGlyphs.bolt, size: 16, fill: 1),
                  label: Text(strings.macEnvSyncToExit),
                ),
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.undo,
                label: strings.macEnvRestore,
                onPressed: writable && !state.busy && state.hasPendingRestore
                    ? onRestoreAll
                    : null,
              ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) => _CardGrid(
              columns: constraints.maxWidth >= 620 ? 2 : 1,
              spacing: 10,
              children: [detectedPanel, systemPanel],
            ),
          ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 12,
                children: [
                  _SwitchRow(
                    title: strings.macEnvAutoMatchExit,
                    subtitle: strings.macEnvAutoMatchExitDesc,
                    value: prefs.autoMatchExitIp,
                    onChanged: state.busy ? null : onToggleAutoMatch,
                  ),
                  const Divider(),
                  _SwitchRow(
                    title: strings.macEnvAutoRestore,
                    subtitle: strings.macEnvAutoRestoreDesc,
                    value: prefs.autoRestoreOnStop,
                    onChanged: state.busy ? null : onToggleAutoRestore,
                  ),
                  const Divider(),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Text(
                        strings.macEnvChromeMode,
                        style: AppTextStyle.subheadline.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                      SegmentedControl<ChromeLanguageMode>(
                        size: TonalButtonSize.compact,
                        value: prefs.chromeLanguageMode,
                        onChanged: state.busy ? (_) {} : onChangeChromeMode,
                        segments: [
                          (
                            ChromeLanguageMode.policy,
                            strings.macEnvChromePolicy,
                          ),
                          (
                            ChromeLanguageMode.profile,
                            strings.macEnvChromeProfileMode,
                          ),
                        ],
                      ),
                    ],
                  ),
                  if (prefs.chromeLanguageMode == ChromeLanguageMode.profile)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          strings.macEnvProfile,
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(color: colors.onSurfaceVariant),
                        ),
                        Chip(
                          label: strings.none,
                          selected: state.profile == null,
                          onPressed: state.busy
                              ? null
                              : () => onSelectProfile(null),
                        ),
                        for (final profile in state.profiles)
                          Chip(
                            label: profile,
                            selected: state.profile == profile,
                            onPressed: state.busy
                                ? null
                                : () => onSelectProfile(profile),
                          ),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class RegionPresetsCard extends StatelessWidget {
  const RegionPresetsCard({
    super.key,
    required this.state,
    required this.writable,
    required this.onApplyRegion,
  });

  final MacEnvironmentState state;
  final bool writable;
  final ValueChanged<EnvironmentRegion> onApplyRegion;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final snapshot = state.snapshot;
    return _ElevatedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.proxies,
            title: strings.macEnvManualPreset,
            subtitle: strings.macEnvManualPresetDesc,
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 780
                  ? 4
                  : constraints.maxWidth >= 500
                  ? 3
                  : 2;
              return _CardGrid(
                columns: cols,
                spacing: 10,
                children: [
                  for (final preset in EnvironmentRegion.values)
                    _RegionPresetTile(
                      region: preset,
                      selected:
                          snapshot?.targetTimezone == preset.timezone &&
                          snapshot?.targetCountryCode == preset.countryCode,
                      enabled: writable && !state.busy,
                      onPressed: () => onApplyRegion(preset),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _RegionPresetTile extends StatelessWidget {
  const _RegionPresetTile({
    required this.region,
    required this.selected,
    required this.enabled,
    required this.onPressed,
  });

  final EnvironmentRegion region;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final base = SurfaceLevel.block.colorOf(colors);
    final fill = selected
        ? Color.alphaBlend(colors.primary.withValues(alpha: 0.1), base)
        : base;
    final shape = AppShape.all(AppCorner.lg);
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: fill,
        shape: selected
            ? shape.copyWith(
                side: BorderSide(color: colors.primary, width: 1.5),
              )
            : shape,
      ),
      child: PressSurface(
        fill: Colors.transparent,
        shape: shape,
        onPressed: enabled ? onPressed : null,
        childFills: true,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TonalChip(
                    label: region.code,
                    color: selected
                        ? colors.primaryContainer
                        : SurfaceLevel.inset.colorOf(colors),
                    foregroundColor: selected
                        ? colors.onPrimaryContainer
                        : colors.onSurface,
                  ),
                  if (selected) const SelectionCheck(),
                ],
              ),
              Text(
                region.label(strings),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.subheadline.of(context, emphasized: true),
              ),
              Text(
                '${region.timezone} · ${region.language}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AiExitsCard extends StatelessWidget {
  const AiExitsCard({
    super.key,
    required this.state,
    required this.verification,
    required this.onRefresh,
  });

  final MacEnvironmentState state;
  final EnvironmentVerification verification;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final observation = state.observation;
    return _ElevatedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.radar,
            title: strings.macEnvAiExits,
            trailing: [
              if (state.observing)
                ActivityIndicator(size: 18, semanticLabel: strings.loading)
              else
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.refresh,
                  label: strings.macEnvRecheck,
                  onPressed: onRefresh,
                ),
            ],
          ),
          LayoutBuilder(
            builder: (context, constraints) => _CardGrid(
              columns: constraints.maxWidth >= 480 ? 2 : 1,
              spacing: 10,
              children: [
                for (final target in AiTraceTarget.values)
                  _AiTraceTile(
                    target: target,
                    trace: observation?.traces[target],
                    expectedCountry:
                        state.snapshot?.targetCountryCode ??
                        state.detectedExitProfile?.countryCode,
                  ),
              ],
            ),
          ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Wrap(
                spacing: 18,
                runSpacing: 8,
                children: [
                  for (final entry in verification.services.entries)
                    _ServiceBadgeItem(
                      label: entry.key.label,
                      entry: entry.value,
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AiTraceTile extends StatelessWidget {
  const _AiTraceTile({
    required this.target,
    required this.trace,
    required this.expectedCountry,
  });

  final AiTraceTarget target;
  final AiExitTraceResult? trace;
  final String? expectedCountry;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final item = trace;
    final mismatch =
        item != null &&
        item.ok &&
        expectedCountry != null &&
        (item.countryCode?.toUpperCase() ?? '') != expectedCountry;
    final (chipLabel, chipFill, chipFg) = switch (item) {
      null => (
        strings.servicePending,
        SurfaceLevel.inset.colorOf(colors),
        colors.onSurfaceVariant,
      ),
      AiExitTraceResult(stage: AiTraceStage.inactive) => (
        strings.macEnvProxyInactive,
        SurfaceLevel.inset.colorOf(colors),
        colors.onSurfaceVariant,
      ),
      AiExitTraceResult(ok: true, ipChange: ExitIpChange.changed) => (
        strings.macEnvIpDrift,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      AiExitTraceResult(ok: true) when mismatch => (
        strings.macEnvMismatch,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      AiExitTraceResult(ok: true) => (
        strings.macEnvIpStable,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
      _ => (item.stage.name, colors.errorContainer, colors.onErrorContainer),
    };

    final meta = item == null
        ? target.host
        : item.ok
        ? [?item.countryCode, ?item.colo, '${item.latencyMs} ms'].join(' · ')
        : item.stage == AiTraceStage.inactive
        ? target.host
        : [
            if (item.httpStatus case final code?) 'HTTP $code',
            ?item.error,
          ].join(' · ');

    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(colors),
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  target.label,
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
                ),
                TonalChip(
                  label: chipLabel,
                  color: chipFill,
                  foregroundColor: chipFg,
                ),
              ],
            ),
            Text(
              item?.ok == true
                  ? item!.ip!
                  : item?.stage == AiTraceStage.inactive
                  ? strings.macEnvProxyInactive
                  : item == null
                  ? strings.servicePending
                  : strings.serviceFailed,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.headline
                  .of(context, emphasized: true)
                  .toTabular,
            ),
            Text(
              meta.isEmpty ? target.host : meta,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption1
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServiceBadgeItem extends StatelessWidget {
  const _ServiceBadgeItem({required this.label, required this.entry});

  final String label;
  final ProbeEntry<ServiceCheck> entry;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final status = entry.value?.status;
    final dotColor = switch (status) {
      ServiceProbeStatus.available => colors.success,
      ServiceProbeStatus.restricted ||
      ServiceProbeStatus.disallowedIsp ||
      ServiceProbeStatus.blocked ||
      ServiceProbeStatus.unsupportedRegion ||
      ServiceProbeStatus.originalsOnly ||
      ServiceProbeStatus.comingSoon => colors.warning,
      ServiceProbeStatus.unavailable ||
      ServiceProbeStatus.timeout ||
      ServiceProbeStatus.failed => colors.error,
      null =>
        entry.phase == ProbePhase.failed
            ? colors.error
            : colors.onSurfaceVariant,
    };
    final text = entry.isLoading
        ? strings.loading
        : switch (entry.value) {
            ServiceCheck(status: ServiceProbeStatus.available, :final delay?) =>
              '$delay ms',
            ServiceCheck(:final status) => _serviceStatusText(strings, status),
            null =>
              entry.phase == ProbePhase.failed
                  ? strings.serviceFailed
                  : strings.servicePending,
          };
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        _StatusDot(dotColor),
        Text(label, style: AppTextStyle.footnote.of(context, emphasized: true)),
        Text(
          text,
          style: AppTextStyle.footnote
              .of(context)
              .toTabular
              .copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }
}

class AiTrafficCard extends StatelessWidget {
  const AiTrafficCard({super.key, required this.observation});

  final AiExitObservation? observation;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final sample = observation?.routeSample ?? const AiRouteSample();
    final hasLeak = sample.hasDirectLeak;
    final (chipLabel, chipFill, chipFg) = hasLeak
        ? (
            '${strings.macEnvRouteDirect} ${sample.directCount}',
            colors.errorContainer,
            colors.onErrorContainer,
          )
        : sample.sampled && sample.total > 0
        ? (
            strings.macEnvMatch,
            colors.successContainer,
            colors.onSuccessContainer,
          )
        : (
            strings.macEnvNoAiTraffic,
            SurfaceLevel.block.colorOf(colors),
            colors.onSurfaceVariant,
          );

    return _ElevatedCard(
      side: hasLeak
          ? BorderSide(color: colors.error.withValues(alpha: 0.5), width: 1.5)
          : BorderSide.none,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.connections,
            title: strings.macEnvAiRoutes,
            iconFill: hasLeak ? colors.errorContainer : null,
            iconColor: hasLeak ? colors.onErrorContainer : null,
            trailing: [
              TonalChip(
                label: chipLabel,
                color: chipFill,
                foregroundColor: chipFg,
              ),
            ],
          ),
          ProportionBar(
            segments: [
              (value: sample.proxyCount, color: colors.success),
              (value: sample.directCount, color: colors.error),
              (value: sample.rejectedCount, color: colors.warning),
              (value: sample.unknownCount, color: colors.outline),
            ],
          ),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              _LegendCount(
                color: colors.success,
                label: strings.macEnvRouteProxy,
                count: sample.proxyCount,
              ),
              _LegendCount(
                color: colors.error,
                label: strings.macEnvRouteDirect,
                count: sample.directCount,
              ),
              _LegendCount(
                color: colors.warning,
                label: strings.macEnvRouteRejected,
                count: sample.rejectedCount,
              ),
              _LegendCount(
                color: colors.outline,
                label: strings.macEnvRouteUnknown,
                count: sample.unknownCount,
              ),
            ],
          ),
          if (hasLeak)
            _AlertStrip(
              glyph: AppGlyphs.error,
              title: strings.macEnvStatusLeak,
              message: [
                strings.macEnvDirectLeakWarning(sample.directCount),
                for (final item in sample.directItems.take(6))
                  '• ${item.host}${item.process.isEmpty ? '' : ' (${item.process})'} · ${item.rule}',
              ].join('\n'),
              fill: colors.errorContainer,
              foreground: colors.onErrorContainer,
            ),
        ],
      ),
    );
  }
}

class _LegendCount extends StatelessWidget {
  const _LegendCount({
    required this.color,
    required this.label,
    required this.count,
  });

  final Color color;
  final String label;
  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 6,
      children: [
        _StatusDot(color),
        Text(
          label,
          style: AppTextStyle.footnote
              .of(context)
              .copyWith(color: colors.onSurfaceVariant),
        ),
        Text(
          '$count',
          style: AppTextStyle.footnote.of(context, emphasized: true).toTabular,
        ),
      ],
    );
  }
}

class DiagnosticsCenterCard extends StatelessWidget {
  const DiagnosticsCenterCard({
    super.key,
    required this.state,
    required this.onRunDiagnostics,
    required this.onCopyReport,
  });

  final MacEnvironmentState state;
  final VoidCallback onRunDiagnostics;
  final ValueChanged<String> onCopyReport;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final report = state.diagnostics;
    return _ElevatedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.speed,
            title: strings.macEnvTabDiagnostics,
            subtitle: report == null
                ? strings.macEnvDiagnosticsHint
                : '${_formatClock(report.startedAt)} · ${report.durationMs} ms',
            trailing: [
              if (report != null)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.copy,
                  label: strings.macEnvCopyReport,
                  onPressed: () => onCopyReport(report.scrubbedText),
                ),
              FilledButton.icon(
                onPressed: state.diagnosing ? null : onRunDiagnostics,
                icon: state.diagnosing
                    ? ActivityIndicator(
                        size: 16,
                        color: colors.onPrimary,
                        semanticLabel: strings.loading,
                      )
                    : const GlyphIcon(AppGlyphs.bolt, size: 16, fill: 1),
                label: Text(strings.macEnvRunDiagnostics),
              ),
            ],
          ),
          if (report == null)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: SurfaceLevel.block.colorOf(colors),
                shape: AppShape.all(AppCorner.lg),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 28,
                ),
                child: Column(
                  spacing: 10,
                  children: [
                    GlyphIcon(
                      AppGlyphs.speed,
                      size: 32,
                      color: colors.onSurfaceVariant,
                    ),
                    Text(
                      strings.macEnvDiagnosticsHint,
                      textAlign: TextAlign.center,
                      style: AppTextStyle.subheadline
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            )
          else ...[
            DecoratedBox(
              decoration: ShapeDecoration(
                color: SurfaceLevel.block.colorOf(colors),
                shape: AppShape.all(AppCorner.lg),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Text(
                      strings.macEnvFindings,
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                    for (final finding in report.findings)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _StatusDot(colors.primary),
                          ),
                          Expanded(
                            child: Text(
                              finding,
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) => _CardGrid(
                columns: constraints.maxWidth >= 680 ? 2 : 1,
                spacing: 10,
                children: [
                  for (final check in report.checks)
                    _DiagnosticCheckTile(check: check),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DiagnosticCheckTile extends StatelessWidget {
  const _DiagnosticCheckTile({required this.check});
  final DiagnosticCheckItem check;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final title = switch (check.id) {
      DiagnosticCheckId.corePorts => strings.macEnvDiagCorePorts,
      DiagnosticCheckId.aiPaths => strings.macEnvDiagAiPaths,
      DiagnosticCheckId.dns => strings.macEnvDiagDns,
      DiagnosticCheckId.conflicts => strings.macEnvDiagConflicts,
      DiagnosticCheckId.systemEnv => strings.macEnvDiagSystemEnv,
    };
    final (dot, fill, fg) = switch (check.status) {
      DiagnosticStatus.ok => (
        colors.success,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
      DiagnosticStatus.warning => (
        colors.warning,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      DiagnosticStatus.error => (
        colors.error,
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      DiagnosticStatus.skipped => (
        colors.onSurfaceVariant,
        SurfaceLevel.inset.colorOf(colors),
        colors.onSurfaceVariant,
      ),
    };
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: SurfaceLevel.block.colorOf(colors),
        shape: AppShape.all(AppCorner.lg),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 6,
          children: [
            Row(
              spacing: 8,
              children: [
                _StatusDot(dot),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                ),
                TonalChip(
                  label: '${check.durationMs} ms',
                  color: fill,
                  foregroundColor: fg,
                ),
              ],
            ),
            Text(check.summary, style: AppTextStyle.footnote.of(context)),
            if (check.detail case final detail?)
              Text(
                detail,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              ),
          ],
        ),
      ),
    );
  }
}

class SystemDnsCard extends StatelessWidget {
  const SystemDnsCard({
    super.key,
    required this.state,
    required this.writable,
    required this.onSelectService,
    required this.onConfigureDns,
    required this.onTestDns,
    required this.onRestoreService,
  });

  final MacEnvironmentState state;
  final bool writable;
  final ValueChanged<String> onSelectService;
  final void Function(String service, List<String> dns) onConfigureDns;
  final VoidCallback onTestDns;
  final ValueChanged<String> onRestoreService;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final service = state.selectedService;
    final dns = state.dns;
    final canRestore =
        writable &&
        !state.busy &&
        service != null &&
        (state.snapshot?.journal.original.containsKey('dns:$service') ?? false);

    return _ElevatedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.dns,
            title: strings.macEnvSystemDns,
            trailing: [
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.edit,
                label: strings.macEnvConfigureDns,
                onPressed:
                    writable && !state.busy && service != null && dns != null
                    ? () => onConfigureDns(service, dns)
                    : null,
              ),
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.radar,
                label: strings.macEnvTestDns,
                onPressed: !state.busy && dns != null ? onTestDns : null,
              ),
              if (canRestore)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.undo,
                  label: strings.macEnvRestoreService,
                  onPressed: () => onRestoreService(service),
                ),
            ],
          ),
          if (state.services.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in state.services)
                  Chip(
                    label: item,
                    selected: item == service,
                    onPressed: state.busy ? null : () => onSelectService(item),
                  ),
              ],
            )
          else
            Text(
              '${strings.macEnvService}: ${strings.none}',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    strings.macEnvCurrentDns,
                    style: AppTextStyle.footnote
                        .of(context, emphasized: true)
                        .copyWith(color: colors.onSurfaceVariant),
                  ),
                  if (dns == null)
                    TonalChip(
                      label: strings.unknown,
                      color: SurfaceLevel.inset.colorOf(colors),
                      foregroundColor: colors.onSurfaceVariant,
                    )
                  else if (dns.isEmpty)
                    TonalChip(
                      label: strings.auto,
                      color: colors.primaryContainer,
                      foregroundColor: colors.onPrimaryContainer,
                    )
                  else
                    for (final server in dns)
                      TonalChip(
                        label: server,
                        color: SurfaceLevel.inset.colorOf(colors),
                        foregroundColor: colors.onSurface,
                      ),
                ],
              ),
            ),
          ),
          if (state.results.isNotEmpty)
            Column(
              spacing: 8,
              children: [
                for (final result in state.results)
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: SurfaceLevel.block.colorOf(colors),
                      shape: AppShape.all(AppCorner.md),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          _StatusDot(
                            result.error == null
                                ? colors.success
                                : colors.error,
                          ),
                          Text(
                            result.server.isEmpty
                                ? strings.system
                                : result.server,
                            style: AppTextStyle.footnote.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              result.error ?? result.answers.join(', '),
                              textAlign: TextAlign.end,
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .toTabular
                                  .copyWith(
                                    color: result.error == null
                                        ? colors.onSurfaceVariant
                                        : colors.error,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class RunningAiGuardCard extends StatelessWidget {
  const RunningAiGuardCard({
    super.key,
    required this.state,
    required this.onScanNow,
    required this.onToggleStopGuard,
  });

  final MacEnvironmentState state;
  final VoidCallback onScanNow;
  final ValueChanged<bool> onToggleStopGuard;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final apps = state.runningAiApps;
    return _ElevatedCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.appsList,
            title: strings.macEnvRunningAiTitle,
            trailing: [
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.refresh,
                label: strings.macEnvScanNow,
                onPressed: state.busy ? null : onScanNow,
              ),
            ],
          ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: apps.isEmpty
                  ? Row(
                      spacing: 8,
                      children: [
                        _StatusDot(colors.success),
                        Expanded(
                          child: Text(
                            strings.macEnvNoRunningAi,
                            style: AppTextStyle.footnote.of(context),
                          ),
                        ),
                      ],
                    )
                  : Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final app in apps)
                          TonalChip(
                            label: app,
                            color: colors.warningContainer,
                            foregroundColor: colors.onWarningContainer,
                          ),
                      ],
                    ),
            ),
          ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: _SwitchRow(
                title: strings.macEnvStopGuard,
                subtitle: strings.macEnvStopGuardDesc,
                value: state.prefs.stopGuardEnabled,
                onChanged: state.busy ? null : onToggleStopGuard,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class EmergencyRecoveryCard extends StatelessWidget {
  const EmergencyRecoveryCard({
    super.key,
    required this.state,
    required this.writable,
    required this.terminateAiApps,
    required this.onToggleTerminateAiApps,
    required this.onEnableNetworkTime,
    required this.onEmergencyDisconnect,
  });

  final MacEnvironmentState state;
  final bool writable;
  final bool terminateAiApps;
  final ValueChanged<bool> onToggleTerminateAiApps;
  final VoidCallback onEnableNetworkTime;
  final VoidCallback onEmergencyDisconnect;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final report = state.report;
    return _ElevatedCard(
      side: BorderSide(color: colors.error.withValues(alpha: 0.45), width: 1.5),
      tint: colors.error.withValues(alpha: 0.03),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.warning,
            title: strings.macEnvEmergency,
            subtitle: strings.macEnvEmergencyDesc,
            iconFill: colors.errorContainer,
            iconColor: colors.onErrorContainer,
          ),
          DecoratedBox(
            decoration: ShapeDecoration(
              color: SurfaceLevel.block.colorOf(colors),
              shape: AppShape.all(AppCorner.lg),
            ),
            child: PressSurface(
              fill: Colors.transparent,
              shape: AppShape.all(AppCorner.lg),
              onPressed: writable && !state.busy
                  ? () => onToggleTerminateAiApps(!terminateAiApps)
                  : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                child: Row(
                  spacing: 6,
                  children: [
                    Checkbox(
                      value: terminateAiApps,
                      onChanged: writable && !state.busy
                          ? (value) => onToggleTerminateAiApps(value ?? false)
                          : null,
                    ),
                    Expanded(
                      child: Text(
                        strings.macEnvTerminateAiOption,
                        style: AppTextStyle.subheadline.of(context),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                style: ButtonStyle.from(
                  backgroundColor: colors.error,
                  foregroundColor: colors.onError,
                  shape: AppShape.full,
                ),
                onPressed: writable && !state.busy
                    ? onEmergencyDisconnect
                    : null,
                icon: const GlyphIcon(AppGlyphs.warning, size: 18, fill: 1),
                label: Text(strings.macEnvDisconnect),
              ),
              TonalButton(
                size: TonalButtonSize.section,
                glyph: AppGlyphs.clock,
                label: strings.macEnvEnableTime,
                onPressed: writable && !state.busy ? onEnableNetworkTime : null,
              ),
            ],
          ),
          if (report != null)
            DecoratedBox(
              decoration: ShapeDecoration(
                color: SurfaceLevel.block.colorOf(colors),
                shape: AppShape.all(AppCorner.lg),
              ),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 8,
                  children: [
                    Text(
                      strings.macEnvRecoveryResult,
                      style: AppTextStyle.caption1
                          .of(context, emphasized: true)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                    for (final step in report.steps)
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 8,
                        children: [
                          GlyphIcon(
                            step.error == null
                                ? AppGlyphs.checkCircle
                                : AppGlyphs.error,
                            size: 16,
                            color: step.error == null
                                ? colors.success
                                : colors.error,
                          ),
                          Expanded(
                            child: Text(
                              '${step.label} — ${step.error ?? strings.done}',
                              style: AppTextStyle.footnote.of(context),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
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
