import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class AiGuardCard extends ConsumerWidget {
  const AiGuardCard({super.key, this.expanded = false});

  final bool expanded;

  void _open(BuildContext context, WidgetRef ref) {
    final inNavigation = ref
        .read(currentNavigationItemsStateProvider)
        .value
        .any((item) => item.label == PageLabel.aiGuard);
    if (inNavigation) {
      ref.read(currentPageLabelProvider.notifier).toPage(PageLabel.aiGuard);
    } else {
      unawaited(BaseNavigator.push(context, const MacEnvironmentView()));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final density = DashboardDensityScope.of(context);
    final scale = DashboardDensityScope.scaleOf(context);
    final mobile = !density.isDesktop;
    final strings = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final colors = DashboardColors.of(context);
    final state = ref.watch(macEnvironmentProvider);
    final running = ref.watch(runTimeProvider.select((time) => time != null));
    final writable = !ref.watch(safeModeProvider);
    final status = resolveAiGuardStatus(
      state: state,
      network: ref.watch(guardNetworkChecksProvider),
      running: running,
    );
    final enabled = state.prefs.enabled;
    final node =
        running &&
            enabled &&
            status.network.guarded &&
            !status.network.aiExitPending
        ? status.network.aiExit
        : null;
    final pending = !running && state.hasPendingRestore && !status.cutOff;
    final headline = pending
        ? strings.macEnvStillApplied
        : status.reviewHeadline(strings);
    final color = pending
        ? colors.warn
        : switch (status.tone) {
            AiGuardTone.protected => colors.ok,
            AiGuardTone.attention => colors.warn,
            AiGuardTone.leak => colorScheme.error,
            AiGuardTone.idle => colorScheme.onSurfaceVariant,
          };
    final figure = mobile
        ? (style: AppTextStyle.title1, top: 12.0)
        : density.isCompact
        ? (style: AppTextStyle.title2, top: 8.0)
        : (style: AppTextStyle.title2, top: 10.0);
    final row = density.isCompact
        ? (
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
            titleStart: 12.0,
            radius: 16.0,
            icon: 32.0,
          )
        : (
            padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
            titleStart: 14.0,
            radius: 20.0,
            icon: 38.0,
          );
    final style = DashboardText.figure(
      context,
      figure.style,
    ).copyWith(letterSpacing: 0, color: color);
    final change = writable && !state.busy
        ? (bool value) => unawaited(
            ref.read(macEnvironmentProvider.notifier).setEnabled(value),
          )
        : null;
    if (expanded) {
      final zone =
          state.detectedExitProfile?.timezone ??
          state.snapshot?.currentTimezone;
      final summary = [
        ?zone,
        if (running && status.issues > 0)
          strings.macEnvChecklistIssues(status.issues)
        else if (running)
          strings.macEnvPassCount(
            status.checks
                .where((check) => check.status == GuardCheckStatus.ok)
                .length,
          ),
      ].join(' · ');
      return DashboardCard(
        semanticLabel: strings.macEnvTitle,
        onTap: () => _open(context, ref),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              spacing: 10,
              children: [
                Expanded(
                  child: DashboardCardHeader(
                    glyph: AppGlyphs.verified,
                    title: strings.macEnvTitle,
                  ),
                ),
                Expanded(
                  child: Text(
                    strings.macEnvFollowProxy,
                    textAlign: TextAlign.end,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: DashboardText.label(context),
                  ),
                ),
                DashboardSwitch(
                  value: enabled,
                  onChanged: change,
                  semanticLabel: strings.macEnvFollowProxy,
                ),
              ],
            ),
            const Spacer(),
            if (node != null) ...[
              _AiExitRow(name: node),
              const SizedBox(height: 4),
            ],
            Row(
              spacing: 8,
              children: [
                Expanded(
                  child: DashboardFitText(
                    headline,
                    style: node == null || status.tone == AiGuardTone.leak
                        ? style
                        : DashboardText.rowTitle(
                            context,
                          ).copyWith(color: color),
                  ),
                ),
                GlyphIcon(
                  AppGlyphs.chevronForward,
                  size: 18,
                  color: colorScheme.onSurfaceVariant,
                ),
              ],
            ),
            if (summary.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: DashboardText.label(context),
              ),
            ],
            const Spacer(),
            Row(
              spacing: 6,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final (id, label) in [
                  (GuardCheckId.dns, 'DNS'),
                  (GuardCheckId.timezone, strings.macEnvTimezone),
                  (GuardCheckId.language, strings.language),
                  (GuardCheckId.chrome, 'Chrome'),
                ])
                  Flexible(
                    child: _CheckIndicator(
                      label: label,
                      status: running
                          ? status[id].status
                          : GuardCheckStatus.unknown,
                      detail: !running
                          ? null
                          : id == GuardCheckId.dns
                          ? status.dnsLabel(strings)
                          : status[id].actual,
                    ),
                  ),
              ],
            ),
          ],
        ),
      );
    }
    return DashboardCard(
      semanticLabel: strings.macEnvTitle,
      onTap: () => _open(context, ref),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: mobile ? MainAxisSize.min : MainAxisSize.max,
        children: [
          DashboardCardHeader(
            glyph: AppGlyphs.verified,
            title: strings.macEnvTitle,
            chevron: true,
          ),
          if (mobile && node != null) ...[
            const SizedBox(height: 10),
            _AiExitRow(name: node),
          ],
          SizedBox(height: figure.top),
          SizedBox(
            height: figure.style.leading * scale,
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: DashboardFitText(headline, style: style),
            ),
          ),
          if (mobile) const SizedBox(height: 14) else const Spacer(),
          LayoutBuilder(
            builder: (context, constraints) {
              final title = strings.macEnvFollowProxy;
              final showIcon = DashboardSwitchRow.iconFits(
                context,
                width: constraints.maxWidth,
                iconSize: row.icon,
                padding: row.padding,
                titles: [title],
              );
              return DashboardSwitchRow(
                glyph: AppGlyphs.target,
                title: title,
                subtitle: !enabled
                    ? strings.disabled
                    : !mobile && node != null
                    ? node
                    : state.detectedExitProfile?.timezone ??
                          state.snapshot?.currentTimezone ??
                          strings.enabled,
                value: enabled,
                iconSize: row.icon,
                padding: showIcon
                    ? row.padding
                    : row.padding.copyWith(left: row.titleStart),
                radius: row.radius,
                showIcon: showIcon,
                onTap: change == null ? null : () => change(!enabled),
                onChanged: change,
              );
            },
          ),
        ],
      ),
    );
  }
}

class _AiExitRow extends StatelessWidget {
  const _AiExitRow({required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final title = context.appLocalizations.macEnvAiExit;
    return Row(
      spacing: 10,
      children: [
        Text(title, style: DashboardText.cardTitle(context)),
        Expanded(
          child: Tooltip(
            message: '$title · $name',
            child: EmojiText(
              name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashboardText.figure(context, AppTextStyle.title2),
            ),
          ),
        ),
      ],
    );
  }
}

class _CheckIndicator extends StatelessWidget {
  const _CheckIndicator({
    required this.label,
    required this.status,
    required this.detail,
  });

  final String label;
  final GuardCheckStatus status;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final strings = context.appLocalizations;
    final (icon, color, description) = switch (status) {
      GuardCheckStatus.ok => (
        AppGlyphs.checkCircle,
        colors.success,
        strings.ipQualityNormal,
      ),
      GuardCheckStatus.warning => (
        AppGlyphs.warning,
        colors.warning,
        strings.macEnvStatusAttention,
      ),
      GuardCheckStatus.error => (AppGlyphs.error, colors.error, strings.error),
      GuardCheckStatus.unknown => (
        AppGlyphs.info,
        colors.outline,
        strings.servicePending,
      ),
    };
    return Tooltip(
      message: [label, description, ?detail].join(' · '),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 5,
        children: [
          GlyphIcon(icon, size: 16, fill: 1, color: color),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: DashboardText.cardTitle(context),
            ),
          ),
        ],
      ),
    );
  }
}
