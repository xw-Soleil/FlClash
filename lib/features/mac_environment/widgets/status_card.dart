part of '../mac_environment_widgets.dart';

class GuardStatusCard extends StatelessWidget {
  const GuardStatusCard({
    super.key,
    required this.state,
    required this.status,
    required this.writable,
    required this.onToggleEnabled,
    required this.onSyncToExit,
    required this.onRestoreAll,
    required this.onOpenBrowser,
    this.onAutoVerify,
    this.onBackgroundAlerts,
    required this.onOpenCleanIp,
  });

  final MacEnvironmentState state;
  final AiGuardStatus status;
  final bool writable;
  final ValueChanged<bool> onToggleEnabled;
  final ValueChanged<EnvironmentProfile> onSyncToExit;
  final VoidCallback onRestoreAll;
  final VoidCallback onOpenBrowser;
  final ValueChanged<bool>? onAutoVerify;
  final ValueChanged<bool>? onBackgroundAlerts;
  final VoidCallback? onOpenCleanIp;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final tone = status.tone;
    final (badgeFill, badgeFg) = _toneColors(colors, tone);
    final detected = state.detectedExitProfile;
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
      if (state.snapshot?.chromeManaged != true) GuardCheckId.chrome,
    ].any((id) => status[id].status == GuardCheckStatus.warning);
    final idle = !writable || state.busy;

    final summary = Row(
      spacing: 14,
      children: [
        DecoratedBox(
          decoration: ShapeDecoration(
            color: badgeFill,
            shape: AppShape.all(AppCorner.md),
          ),
          child: SizedBox.square(
            dimension: 44,
            child: Center(
              child: GlyphIcon(glyph, size: 23, fill: 1, color: badgeFg),
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 3,
            children: [
              Text(
                status.reviewHeadline(strings),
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
    );
    final toggle = _SwitchRow(
      title: strings.macEnvFollowProxy,
      subtitle: strings.macEnvFollowBrief,
      detail: strings.macEnvFollowProxyDesc,
      value: state.prefs.enabled,
      onChanged: idle ? null : onToggleEnabled,
    );
    final sync = differs && detected != null;
    final openBrowser = state.busy || state.checkingBrowser
        ? null
        : onOpenBrowser;
    final browserLabel = state.browserCheck == null
        ? strings.macEnvBrowser
        : strings.macEnvReverify;
    final buttons = [
      if (sync)
        FilledButton.icon(
          onPressed: idle ? null : () => onSyncToExit(detected),
          icon: const GlyphIcon(AppGlyphs.bolt, size: 16, fill: 1),
          label: Text(strings.macEnvSyncToExit),
        ),
      if (!sync && state.browserCheck?.chrome != true)
        FilledButton.icon(
          onPressed: openBrowser,
          icon: const GlyphIcon(AppGlyphs.proxies, size: 16, fill: 1),
          label: Text(browserLabel),
        )
      else
        TonalButton(
          size: TonalButtonSize.compact,
          glyph: AppGlyphs.proxies,
          label: browserLabel,
          onPressed: openBrowser,
        ),
      if (onOpenCleanIp != null)
        TonalButton(
          size: TonalButtonSize.compact,
          glyph: AppGlyphs.openExternal,
          label: strings.macEnvCleanIp,
          onPressed: state.busy ? null : onOpenCleanIp,
        ),
      if (state.hasPendingRestore)
        TonalButton(
          size: TonalButtonSize.compact,
          glyph: AppGlyphs.undo,
          label: strings.macEnvRestore,
          onPressed: idle ? null : onRestoreAll,
        ),
    ];
    return _GuardCard(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context).scale(1);
          final bannerScale = math.max(1.0, scale);
          const gap = 20.0;
          final groupWidth = math.min(
            304 * bannerScale,
            constraints.maxWidth / 3,
          );
          final actionRoom = constraints.maxWidth - 2 * (groupWidth + gap);
          final inline =
              onOpenCleanIp == null && actionRoom >= 212 * bannerScale;
          final actions = Wrap(
            alignment: inline ? WrapAlignment.end : WrapAlignment.start,
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: buttons,
          );
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 12,
            children: [
              if (inline)
                Row(
                  spacing: gap,
                  children: [
                    Expanded(child: summary),
                    SizedBox(width: groupWidth, child: toggle),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: actionRoom),
                      child: actions,
                    ),
                  ],
                )
              else if (constraints.maxWidth < 710 * scale)
                Column(
                  spacing: 12,
                  children: [summary, const Divider(height: 1), toggle],
                )
              else
                Row(
                  spacing: gap,
                  children: [
                    Expanded(flex: 6, child: summary),
                    Expanded(flex: 5, child: toggle),
                  ],
                ),
              if (onBackgroundAlerts != null) ...[
                const Divider(height: 1),
                _SwitchRow(
                  title: strings.macEnvBackgroundAlerts,
                  subtitle: strings.macEnvBackgroundAlertsHint,
                  value: state.prefs.backgroundAlerts,
                  onChanged: idle ? null : onBackgroundAlerts,
                ),
              ],
              if (onAutoVerify != null) ...[
                const Divider(height: 1),
                _SwitchRow(
                  title: strings.macEnvAutoVerify,
                  subtitle: strings.macEnvAutoVerifyHint,
                  value: state.prefs.autoVerifyBrowser,
                  onChanged: writable && !state.busy ? onAutoVerify : null,
                ),
              ],
              if (state.checkingBrowser)
                Text(
                  strings.macEnvBrowserPending,
                  style: AppTextStyle.footnote.of(context),
                )
              else if (state.browserCheck case final check?)
                _BrowserResult(state: state, check: check),
              if (state.error case final error?)
                _AlertStrip(
                  glyph: AppGlyphs.error,
                  title: strings.error,
                  message: error,
                  fill: colors.errorContainer,
                  foreground: colors.onErrorContainer,
                ),
              if (!inline) actions,
            ],
          );
        },
      ),
    );
  }
}

class _BrowserResult extends StatelessWidget {
  const _BrowserResult({required this.state, required this.check});

  final MacEnvironmentState state;
  final BrowserCheck check;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final language =
        state.detectedExitProfile?.language ?? state.snapshot?.targetLanguage;
    final zone =
        state.detectedExitProfile?.timezone ?? state.snapshot?.targetTimezone;
    final matches = language == null || zone == null
        ? null
        : check.matches(language, zone);
    return _Block(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          Text(
            [
              if (check.chrome) 'Chrome',
              ?state.profile,
              strings.macEnvVerify,
              if (matches != null)
                matches ? strings.macEnvMatch : strings.macEnvMismatch,
            ].join(' · '),
            style: AppTextStyle.subheadline.of(context, emphasized: true),
          ),
          Text(
            [
              'Accept-Language   ${check.acceptLanguage.isEmpty ? strings.unknown : check.acceptLanguage}',
              'navigator.languages   ${check.languages.join(', ')}',
              '${strings.macEnvTimezone}   ${check.timezone}',
            ].join('\n'),
            style: AppTextStyle.footnote.of(context).toTabular,
          ),
          if (matches == false && check.chrome)
            Text(
              state.snapshot?.chromeManaged == true
                  ? strings.macEnvChromeManaged
                  : strings.macEnvChromeGuide,
              style: AppTextStyle.footnote.of(context),
            ),
        ],
      ),
    );
  }
}
