part of '../mac_environment_widgets.dart';

class GuardStatusCard extends StatelessWidget {
  const GuardStatusCard({
    super.key,
    required this.state,
    required this.status,
    required this.writable,
    required this.onToggleEnabled,
    required this.onEditHome,
    required this.onSyncToExit,
    required this.onRestoreAll,
    required this.onOpenBrowser,
    required this.onOpenCleanIp,
  });

  final MacEnvironmentState state;
  final AiGuardStatus status;
  final bool writable;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<String?> onEditHome;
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
    final detected = state.detectedExitProfile;
    final home = state.prefs.homeTimezone ?? state.snapshot?.currentTimezone;
    final glyph = switch (tone) {
      AiGuardTone.protected => AppGlyphs.verified,
      AiGuardTone.attention => AppGlyphs.warning,
      AiGuardTone.leak => AppGlyphs.error,
      AiGuardTone.idle => AppGlyphs.lock,
    };
    final checkedAt = state.observation?.checkedAt;
    final subtitle = [
      if (detected != null)
        '${formatProfileLocation(detected)} · ${detected.timezone}'
      else if (state.hasPendingRestore)
        strings.macEnvStillApplied
      else if (status.exit == GuardExitState.stopped)
        strings.macEnvNoExitHint
      else if (status.exit == GuardExitState.none)
        strings.macEnvNoAiExitHint,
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
                      status.headline(strings),
                      style: AppTextStyle.title3.of(context, emphasized: true),
                    ),
                    if (subtitle.isNotEmpty)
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
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                _SwitchRow(
                  title: strings.macEnvFollowProxy,
                  subtitle: strings.macEnvFollowProxyDesc,
                  value: state.prefs.enabled,
                  onChanged: idle ? null : onToggleEnabled,
                ),
                const Divider(),
                _HomeZoneRow(
                  zone: home,
                  onEdit: idle ? null : () => onEditHome(home),
                ),
              ],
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

class _HomeZoneRow extends StatelessWidget {
  const _HomeZoneRow({required this.zone, required this.onEdit});

  final String? zone;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    return Row(
      spacing: 12,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              Wrap(
                spacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    strings.macEnvHomeZone,
                    style: AppTextStyle.subheadline.of(
                      context,
                      emphasized: true,
                    ),
                  ),
                  Text(
                    zone ?? strings.unknown,
                    style: AppTextStyle.subheadline
                        .of(context)
                        .toTabular
                        .copyWith(color: colors.primary),
                  ),
                ],
              ),
              Text(
                strings.macEnvHomeZoneDesc,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        TonalButton(
          size: TonalButtonSize.compact,
          label: strings.edit,
          onPressed: onEdit,
        ),
      ],
    );
  }
}
