import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_view.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/views/dashboard/layout.dart';
import 'package:fl_clash/views/dashboard/style.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'card.dart';

class AiGuardCard extends ConsumerWidget {
  const AiGuardCard({super.key});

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
      exit: ref.watch(
        outboundIpProbeProvider.select((s) => s.valueOf(routedOutbound)),
      ),
      network: ref.watch(guardNetworkChecksProvider),
      running: running,
    );
    final enabled = state.prefs.enabled;
    final (headline, color) = switch (status.tone) {
      AiGuardTone.protected => (strings.macEnvStatusProtected, colors.ok),
      AiGuardTone.attention => (strings.macEnvStatusAttention, colors.warn),
      AiGuardTone.leak => (strings.macEnvStatusLeak, colorScheme.error),
      AiGuardTone.idle => (
        !enabled
            ? strings.macEnvStatusOff
            : running
            ? strings.macEnvResolvingExit
            : strings.macEnvProxyInactive,
        colorScheme.onSurfaceVariant,
      ),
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
