import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/service_probe.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/providers/outbound_ip.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/prism_ui.dart';

class AiGuardStatusPill extends ConsumerWidget {
  const AiGuardStatusPill({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final colorScheme = context.colorScheme;
    final env = ref.watch(macEnvironmentProvider);
    final exit = ref.watch(
      outboundIpProbeProvider.select((state) => state.valueOf(routedOutbound)),
    );
    final snapshot = env.snapshot;
    final detected = env.detectedExitProfile;
    final region = snapshot?.targetRegion;
    final tzMatch = detected == null
        ? null
        : snapshot?.timezoneCheck(detected.timezone).matches;
    final countryMatch = snapshot?.exitCheck(exit?.countryCode).matches;
    final hasMismatch =
        tzMatch == false || (tzMatch == null && countryMatch == false);
    final observation = env.observation;
    final hasLeak = observation?.hasDirectLeak ?? false;
    final hasAttention =
        (observation?.hasIpDrift ?? false) ||
        env.conflictProxyApps.isNotEmpty ||
        hasMismatch ||
        env.error != null;
    final activeCode =
        region?.code ??
        snapshot?.targetCountryCode ??
        (tzMatch == true ? detected?.countryCode : null);

    final (glyph, label, fill, foreground) = hasLeak
        ? (
            AppGlyphs.error,
            '${strings.macEnvTitle} · ${strings.macEnvRouteDirect}',
            colorScheme.errorContainer,
            colorScheme.onErrorContainer,
          )
        : hasAttention
        ? (
            AppGlyphs.warning,
            tzMatch == false
                ? '${strings.macEnvTitle} · ${strings.macEnvTzMismatch}'
                : strings.macEnvTitle,
            colorScheme.warningContainer,
            colorScheme.onWarningContainer,
          )
        : activeCode != null
        ? (
            AppGlyphs.verified,
            '${strings.macEnvTitle} · $activeCode',
            colorScheme.successContainer,
            colorScheme.onSuccessContainer,
          )
        : (
            AppGlyphs.verified,
            strings.macEnvTitle,
            context.raisedSurfaceLevel.colorOf(colorScheme),
            colorScheme.onSurface,
          );

    final pane = TonalButtonTheme.glassOf(context)
        ? LiquidGlassStyle.tinted(colorScheme, fill)
        : null;

    return Tooltip(
      message: strings.macEnvTitle,
      child: ElasticPress(
        child: FilledButton.icon(
          style: ButtonStyle.from(
            backgroundColor: pane == null ? fill : Colors.transparent,
            foregroundColor: foreground,
            backgroundBuilder: pane == null
                ? null
                : LiquidGlass.buttonBackground((_) => pane),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            minimumSize: Size(0, TonalButtonSize.section.button),
            shape: AppShape.full,
            pressLook: PressLook.none,
          ),
          onPressed: () => ref
              .read(currentPageLabelProvider.notifier)
              .toPage(PageLabel.aiGuard),
          icon: GlyphIcon(glyph, size: 16, fill: 1),
          label: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.subheadline
                .of(context, emphasized: true)
                .copyWith(color: foreground),
          ),
        ),
      ),
    );
  }
}
