part of '../mac_environment_widgets.dart';

class RunningAiGuardCard extends StatelessWidget {
  const RunningAiGuardCard({
    super.key,
    required this.state,
    required this.onScanNow,
  });

  final MacEnvironmentState state;
  final VoidCallback onScanNow;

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
          _Block(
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
        ],
      ),
    );
  }
}

/// Shown while the Core is down under the guard and Claude is kept closed.
class GuardCutOffCard extends StatelessWidget {
  const GuardCutOffCard({
    super.key,
    required this.killed,
    required this.writable,
    required this.onRestart,
  });

  final List<String> killed;
  final bool writable;
  final VoidCallback onRestart;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    return _ElevatedCard(
      side: BorderSide(color: colors.error.withValues(alpha: 0.45), width: 1.5),
      tint: colors.error.withValues(alpha: 0.03),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.error,
            title: strings.macEnvCoreLost,
            subtitle: killed.isEmpty
                ? strings.macEnvCutOffDesc
                : strings.macEnvCutOffKilled(killed.join('、')),
            iconFill: colors.errorContainer,
            iconColor: colors.onErrorContainer,
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              style: ButtonStyle.from(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
                shape: AppShape.full,
              ),
              onPressed: writable ? onRestart : null,
              icon: const GlyphIcon(AppGlyphs.refresh, size: 18, fill: 1),
              label: Text(strings.macEnvRestartProxy),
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
    required this.onEmergencyDisconnect,
  });

  final MacEnvironmentState state;
  final bool writable;
  final bool terminateAiApps;
  final ValueChanged<bool> onToggleTerminateAiApps;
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
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              style: ButtonStyle.from(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
                shape: AppShape.full,
              ),
              onPressed: writable && !state.busy ? onEmergencyDisconnect : null,
              icon: const GlyphIcon(AppGlyphs.warning, size: 18, fill: 1),
              label: Text(strings.macEnvDisconnect),
            ),
          ),
          if (report != null)
            _Block(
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
        ],
      ),
    );
  }
}
