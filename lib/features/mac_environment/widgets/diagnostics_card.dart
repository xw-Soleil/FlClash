part of '../mac_environment_widgets.dart';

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
    return _GuardCard(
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
          if (report != null) ...[
            _Block(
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
          if (state.proxies.processes.isNotEmpty) ...[
            _SectionHeader(
              glyph: AppGlyphs.appsList,
              title: strings.macEnvProxyProcesses,
              trailing: [
                Consumer(
                  builder: (_, ref, _) => TonalButton(
                    size: TonalButtonSize.compact,
                    glyph: AppGlyphs.refresh,
                    label: strings.macEnvScanNow,
                    onPressed: state.busy || state.diagnosing
                        ? null
                        : () => unawaited(
                            ref
                                .read(macEnvironmentProvider.notifier)
                                .scanProcesses(),
                          ),
                  ),
                ),
              ],
            ),
            _ProcessList(
              items: state.proxies.processes,
              busy: state.busy || state.diagnosing,
              hint: strings.macEnvHelperHint,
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
    return _Block(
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
                  style: AppTextStyle.subheadline.of(context, emphasized: true),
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
    );
  }
}
