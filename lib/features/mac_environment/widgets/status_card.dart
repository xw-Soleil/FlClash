part of '../mac_environment_widgets.dart';

class GuardStatusCard extends StatelessWidget {
  const GuardStatusCard({
    super.key,
    required this.state,
    required this.status,
    required this.running,
    required this.writable,
    required this.onToggleEnabled,
    required this.onSyncToExit,
    required this.onRestoreAll,
    required this.onOpenBrowser,
    required this.onOpenCleanIp,
  });

  final MacEnvironmentState state;
  final AiGuardStatus status;
  final bool running;
  final bool writable;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<EnvironmentProfile> onSyncToExit;
  final VoidCallback onRestoreAll;
  final VoidCallback onOpenBrowser;
  final VoidCallback onOpenCleanIp;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final tone = status.tone;
    final (badgeFill, badgeFg, accent) = _toneColors(colors, tone);
    final snapshot = state.snapshot;
    final detected = state.detectedExitProfile;
    final region = snapshot?.targetRegion;
    final (glyph, headline) = switch (tone) {
      AiGuardTone.protected => (
        AppGlyphs.verified,
        strings.macEnvStatusProtected,
      ),
      AiGuardTone.attention => (
        AppGlyphs.warning,
        strings.macEnvStatusAttention,
      ),
      AiGuardTone.leak => (AppGlyphs.error, strings.macEnvStatusLeak),
      AiGuardTone.idle => (
        AppGlyphs.lock,
        !state.prefs.enabled
            ? strings.macEnvStatusOff
            : running
            ? strings.macEnvResolvingExit
            : strings.macEnvProxyInactive,
      ),
    };
    final place = detected != null
        ? '${formatProfileLocation(detected)} · ${detected.timezone}'
        : region != null
        ? '${region.label(strings)} (${region.code})'
        : switch (snapshot?.targetCountryCode) {
            final code? => [code, ?snapshot?.targetTimezone].join(' · '),
            null => null,
          };
    final checkedAt = state.observation?.checkedAt;
    final subtitle = [
      place ?? strings.macEnvNoExitHint,
      if (checkedAt != null) strings.macEnvCheckedAt(_formatClock(checkedAt)),
    ].join(' · ');
    final differs = [
      GuardCheckId.timezone,
      GuardCheckId.language,
      GuardCheckId.chrome,
    ].any((id) => status[id].status == GuardCheckStatus.warning);
    final idle = !writable || state.busy;

    return _ElevatedCard(
      side: tone == AiGuardTone.idle
          ? BorderSide.none
          : BorderSide(color: accent.withValues(alpha: 0.35), width: 1.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          Row(
            spacing: 14,
            children: [
              DecoratedBox(
                decoration: ShapeDecoration(
                  color: badgeFill,
                  shape: AppShape.all(AppCorner.md),
                ),
                child: SizedBox.square(
                  dimension: 52,
                  child: Center(
                    child: GlyphIcon(glyph, size: 26, fill: 1, color: badgeFg),
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 3,
                  children: [
                    Text(
                      headline,
                      style: AppTextStyle.title3.of(context, emphasized: true),
                    ),
                    Text(
                      subtitle,
                      style: AppTextStyle.footnote
                          .of(context)
                          .toTabular
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
            ],
          ),
          _Block(
            child: _SwitchRow(
              title: strings.macEnvFollowProxy,
              subtitle: strings.macEnvFollowProxyDesc,
              value: state.prefs.enabled,
              onChanged: idle ? null : onToggleEnabled,
            ),
          ),
          if (state.error case final error?)
            _AlertStrip(
              glyph: AppGlyphs.error,
              title: strings.error,
              message: error,
              fill: colors.errorContainer,
              foreground: colors.onErrorContainer,
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (differs && detected != null)
                FilledButton.icon(
                  onPressed: idle ? null : () => onSyncToExit(detected),
                  icon: const GlyphIcon(AppGlyphs.bolt, size: 16, fill: 1),
                  label: Text(strings.macEnvSyncToExit),
                ),
              if (state.hasPendingRestore)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.undo,
                  label: strings.macEnvRestore,
                  onPressed: idle ? null : onRestoreAll,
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
    );
  }
}
