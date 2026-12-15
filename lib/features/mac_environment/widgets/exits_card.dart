part of '../mac_environment_widgets.dart';

class AiExitsCard extends StatelessWidget {
  const AiExitsCard({
    super.key,
    required this.state,
    required this.verification,
    required this.network,
    required this.running,
    required this.writable,
    required this.onPick,
    required this.onOpenCleanIp,
    required this.onRefresh,
    this.onChain,
    this.chainSummary,
    this.chainReady = false,
  });

  final MacEnvironmentState state;
  final EnvironmentVerification verification;
  final GuardNetworkChecks network;
  final bool running;
  final bool writable;
  final VoidCallback onPick;
  final VoidCallback onOpenCleanIp;
  final VoidCallback onRefresh;
  final VoidCallback? onChain;
  final Widget? chainSummary;
  final bool chainReady;

  bool get showsProbes =>
      running &&
      state.cutOff == null &&
      (chainSummary == null || chainReady) &&
      (!network.guarded || (!network.aiExitPending && network.aiExit != null));

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final observation = state.observation;
    final active = running && state.cutOff == null;
    final ready =
        active && network.guarded && !network.aiExitPending && writable;
    final reason = !writable
        ? strings.safeMode
        : !network.guarded
        ? strings.macEnvExitDisabled
        : !active
        ? strings.macEnvExitStopped
        : strings.macEnvExitPending;
    return _GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.target,
            title: strings.macEnvDedicatedExit,
            minTitleHeight: TonalButtonSize.compact.button,
            trailing: [
              if (chainSummary == null)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.link,
                  label: strings.proxyChains,
                  onPressed: state.busy ? null : onChain,
                ),
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.openExternal,
                label: strings.macEnvCleanIp,
                onPressed: state.busy ? null : onOpenCleanIp,
              ),
              if (state.observing)
                ActivityIndicator(size: 18, semanticLabel: strings.loading)
              else if (active)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.refresh,
                  label: strings.macEnvExitRetest,
                  onPressed: state.busy ? null : onRefresh,
                ),
            ],
          ),
          if (chainSummary case final summary?)
            summary
          else if (ready)
            _AiProxyChoice(
              name: network.aiExit,
              onPressed: state.busy ? null : onPick,
            )
          else
            Text(
              reason,
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: context.colorScheme.onSurfaceVariant),
            ),
          if (showsProbes) ...[
            LayoutBuilder(
              builder: (context, constraints) => _CardGrid(
                columns:
                    constraints.maxWidth >=
                        344 * MediaQuery.textScalerOf(context).scale(1)
                    ? 2
                    : 1,
                spacing: 10,
                children: [
                  for (final target in AiTraceTarget.values)
                    _AiTraceTile(
                      target: target,
                      trace: observation?.proxyRunning == true
                          ? observation?.traces[target]
                          : null,
                      expectedCountry:
                          state.snapshot?.targetCountryCode ??
                          state.detectedExitProfile?.countryCode,
                    ),
                ],
              ),
            ),
            if (verification.services.isNotEmpty) ...[
              const Divider(height: 1),
              Wrap(
                spacing: 16,
                runSpacing: 8,
                children: [
                  for (final entry in verification.services.entries)
                    _ServiceBadgeItem(
                      label: entry.key.label,
                      entry: entry.value,
                    ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _AiProxyChoice extends ConsumerWidget {
  const _AiProxyChoice({required this.name, required this.onPressed});

  final String? name;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final proxy = name;
    final testUrl = ref.watch(
      groupsProvider.select(
        (groups) => groups.getGroup(aiGuardGroupName)?.testUrl,
      ),
    );
    final delay = proxy == null
        ? null
        : ref.watch(delayProvider(proxyName: proxy, testUrl: testUrl));
    final latency = switch (delay) {
      null || 0 => null,
      final ms when ms > 0 => '$ms ms',
      final failure => delayFailureText(failure, strings),
    };
    final actionLabel = proxy == null
        ? strings.macEnvAiExitPick
        : strings.macEnvExitChange;
    final accent = onPressed == null ? colors.onSurfaceVariant : colors.primary;
    return PressSurface(
      shape: AppShape.all(AppCorner.md),
      fill: SurfaceLevel.block.colorOf(colors),
      onPressed: onPressed,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          spacing: 12,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 4,
                children: [
                  Tooltip(
                    message: proxy ?? strings.macEnvAiExitBlocked,
                    child: Text(
                      proxy ?? strings.macEnvAiExitBlocked,
                      maxLines: proxy == null ? null : 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.headline
                          .of(context, emphasized: true)
                          .copyWith(
                            color: proxy == null
                                ? colors.error
                                : colors.onSurface,
                          ),
                    ),
                  ),
                  if (proxy != null)
                    Text(
                      latency == null
                          ? '${strings.delay} —'
                          : '${strings.delay} · $latency',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote
                          .of(context, emphasized: true)
                          .toTabular
                          .copyWith(
                            color: latency == null
                                ? colors.onSurfaceVariant
                                : colors.delayColor(delay),
                          ),
                    ),
                ],
              ),
            ),
            GlyphIcon(AppGlyphs.swap, size: 18, color: accent),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 108),
              child: Text(
                actionLabel,
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .copyWith(color: accent),
              ),
            ),
          ],
        ),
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
        strings.macEnvExitRegionMismatch,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      AiExitTraceResult(ok: true) => (
        item.ipChange == ExitIpChange.same ? strings.macEnvIpStable : null,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
      _ => (item.stage.name, colors.errorContainer, colors.onErrorContainer),
    };

    final meta = item == null
        ? target.host
        : item.ok
        ? [
            ?item.countryCode,
            ?item.colo,
            if (item.latencyMs > 0) '${item.latencyMs} ms',
          ].join(' · ')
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
              if (chipLabel != null)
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
        Flexible(
          child: Text(
            text,
            style: AppTextStyle.footnote
                .of(context)
                .toTabular
                .copyWith(color: colors.onSurfaceVariant),
          ),
        ),
      ],
    );
  }
}

typedef _RouteSegment = ({String label, int count, Color color});

class AiTrafficCard extends StatelessWidget {
  const AiTrafficCard({
    super.key,
    required this.sample,
    required this.onOpen,
    required this.compact,
    required this.status,
  });

  final VoidCallback onOpen;
  final AiRouteSample sample;
  final bool compact;
  final GuardCheckStatus status;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final segments = <_RouteSegment>[
      (
        label: strings.macEnvRouteProxy,
        count: sample.proxyCount,
        color: colors.success,
      ),
      (
        label: strings.macEnvRouteDirect,
        count: sample.directCount,
        color: colors.error,
      ),
      (
        label: strings.macEnvRouteRejected,
        count: sample.rejectedCount,
        color: colors.warning,
      ),
      (
        label: strings.macEnvRouteUnknown,
        count: sample.unknownCount,
        color: colors.outline,
      ),
    ];
    final hasLeak = status == GuardCheckStatus.error;
    final (chipLabel, chipFill, chipFg) = switch (status) {
      GuardCheckStatus.error => (
        '${strings.macEnvRouteDirect} ${sample.directCount}',
        colors.errorContainer,
        colors.onErrorContainer,
      ),
      GuardCheckStatus.warning => (
        strings.macEnvRouteReview,
        colors.warningContainer,
        colors.onWarningContainer,
      ),
      GuardCheckStatus.ok => (
        strings.macEnvOnlyProxied,
        colors.successContainer,
        colors.onSuccessContainer,
      ),
      GuardCheckStatus.unknown => (
        sample.sampled && sample.total == 0
            ? strings.macEnvNoAiTraffic
            : strings.servicePending,
        SurfaceLevel.block.colorOf(colors),
        colors.onSurfaceVariant,
      ),
    };

    return _GuardCard(
      onPressed: onOpen,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.connections,
            title: strings.macEnvAiRoutes,
            minTitleHeight: TonalButtonSize.compact.button,
            iconColor: hasLeak ? colors.error : null,
            trailing: [
              TonalChip(
                label: chipLabel,
                color: chipFill,
                foregroundColor: chipFg,
              ),
              Tooltip(
                message: strings.macEnvAppRoutes,
                child: GlyphIcon(
                  AppGlyphs.chevronForward,
                  size: 16,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          Flexible(
            child: Center(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final scale = MediaQuery.textScalerOf(context).scale(1);
                  if (compact || constraints.maxWidth < 344 * scale) {
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: 12,
                      children: [
                        if (sample.total > 0)
                          ProportionBar(
                            segments: [
                              for (final item in segments)
                                (value: item.count, color: item.color),
                            ],
                          ),
                        Wrap(
                          spacing: 16,
                          runSpacing: 8,
                          children: [
                            for (final item in segments)
                              _LegendCount(
                                segment: item,
                                sampled: sample.sampled,
                              ),
                          ],
                        ),
                      ],
                    );
                  }
                  final diameter = math.min(
                    174.0 * scale,
                    constraints.maxWidth * .39,
                  );
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    spacing: 20,
                    children: [
                      _SampleRing(
                        segments: segments,
                        total: sample.sampled ? sample.total : null,
                        diameter: diameter,
                      ),
                      Flexible(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(maxWidth: 272 * scale),
                          child: _Block(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              spacing: 10,
                              children: [
                                for (final item in segments) ...[
                                  if (item != segments.first)
                                    const Divider(height: 1),
                                  _LegendCount(
                                    segment: item,
                                    sampled: sample.sampled,
                                    total: sample.total,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SampleRing extends StatelessWidget {
  const _SampleRing({
    required this.segments,
    required this.total,
    required this.diameter,
  });

  final List<_RouteSegment> segments;
  final int? total;
  final double diameter;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    return SizedBox.square(
      dimension: diameter,
      child: CustomPaint(
        painter: _SamplePainter(
          segments.map((s) => (s.count, s.color)).toList(),
          SurfaceLevel.inset.colorOf(colors),
        ),
        child: Padding(
          padding: EdgeInsets.all(diameter * .18),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              children: [
                Text(
                  total?.toString() ?? '—',
                  style: AppTextStyle.largeTitle
                      .of(context, emphasized: true)
                      .toTabular,
                ),
                Text(
                  context.appLocalizations.liveConnections,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SamplePainter extends CustomPainter {
  const _SamplePainter(this.segments, this.empty);

  final List<(int, Color)> segments;
  final Color empty;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * .095;
    final ring = (Offset.zero & size).deflate(stroke / 2);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    final active = segments.where((s) => s.$1 > 0).toList();
    if (active.length <= 1) {
      canvas.drawOval(ring, paint..color = active.firstOrNull?.$2 ?? empty);
      return;
    }
    final total = active.fold(0, (n, s) => n + s.$1);
    var start = -math.pi / 2;
    for (final (count, color) in active) {
      final sweep = 2 * math.pi * count / total;
      final gap = math.min(6 / ring.width, sweep / 4);
      canvas.drawArc(
        ring,
        start + gap / 2,
        sweep - gap,
        false,
        paint..color = color,
      );
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(_SamplePainter oldDelegate) =>
      oldDelegate.empty != empty || !listEquals(segments, oldDelegate.segments);
}

class _LegendCount extends StatelessWidget {
  const _LegendCount({
    required this.segment,
    required this.sampled,
    this.total,
  });

  final _RouteSegment segment;
  final bool sampled;
  final int? total;

  String _share(int sum) {
    if (sum == 0 || !sampled) return '—';
    final percent = 100 * segment.count / sum;
    if (percent > 0 && percent < 1) return '<1%';
    if (percent < 100 && percent > 99) return '>99%';
    return '${percent.round()}%';
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final label = Text(
      segment.label,
      style: AppTextStyle.subheadline.of(context),
    );
    return Row(
      mainAxisSize: total == null ? MainAxisSize.min : MainAxisSize.max,
      spacing: 8,
      children: [
        _StatusDot(segment.color),
        if (total == null) Flexible(child: label) else Expanded(child: label),
        Text(
          sampled ? '${segment.count}' : '—',
          style: AppTextStyle.subheadline
              .of(context, emphasized: true)
              .toTabular,
        ),
        if (total case final sum?)
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(52),
            child: Text(
              _share(sum),
              textAlign: TextAlign.end,
              style: AppTextStyle.footnote
                  .of(context)
                  .toTabular
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          ),
      ],
    );
  }
}

class AiDirectAlert extends StatelessWidget {
  const AiDirectAlert({super.key, required this.sample});

  final AiRouteSample sample;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    return _AlertStrip(
      glyph: AppGlyphs.error,
      title: strings.macEnvStatusLeak,
      message: [
        strings.macEnvDirectLeakWarning(sample.directCount),
        for (final item in sample.directItems.take(6))
          '• ${item.host}${item.process.isEmpty ? '' : ' (${item.process})'} · ${item.rule}',
      ].join('\n'),
      fill: colors.errorContainer,
      foreground: colors.onErrorContainer,
    );
  }
}
