part of '../mac_environment_widgets.dart';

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

    return _Block(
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
