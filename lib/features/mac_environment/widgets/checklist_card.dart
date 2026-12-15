part of '../mac_environment_widgets.dart';

class GuardChecklistCard extends StatelessWidget {
  const GuardChecklistCard({
    super.key,
    required this.state,
    required this.status,
    required this.running,
    required this.writable,
    required this.onEnableTun,
    required this.onDisableIpv6,
  });

  final MacEnvironmentState state;
  final AiGuardStatus status;
  final bool running;
  final bool writable;
  final VoidCallback onEnableTun;
  final VoidCallback onDisableIpv6;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final snapshot = state.snapshot;
    final values = snapshot?.values ?? const <String, Object?>{};
    final sample = state.routeSample;
    final exit = state.detectedExitProfile;
    final exitLabel = exit == null ? null : guardExitLabel(strings, exit);
    final pending = running
        ? strings.servicePending
        : strings.macEnvProxyInactive;
    String? expected(GuardCheck check) => switch (check.expected) {
      final value? => strings.macEnvExpected(value),
      null => null,
    };
    final guarded = status.network.guarded;
    final active = running ? state.dnsPath?.core : null;
    final exitText = status.exit == GuardExitState.resolving
        ? strings.servicePending
        : status.exitText(strings);

    final rows = [
      for (final check in status.reviewOrder)
        switch (check.id) {
          GuardCheckId.exit => _CheckRow(
            status: check.status,
            title: strings.outboundIp,
            value: check.actual ?? exitText,
            hint: check.status == GuardCheckStatus.warning
                ? strings.macEnvIpDrift
                : exitLabel,
          ),
          GuardCheckId.timezone => _CheckRow(
            status: check.status,
            title: strings.macEnvTimezone,
            value: check.actual ?? strings.unknown,
            hint: [
              ?expected(check),
              if (exit?.exitIp case final ip?)
                strings.macEnvBasis('$exitLabel $ip'),
              if (values['autoTimezone'] == true)
                '${strings.macEnvAutoZone}: ${strings.enabled}',
            ].join(' · '),
          ),
          GuardCheckId.language => _CheckRow(
            status: check.status,
            title: strings.language,
            value: [
              check.actual ?? strings.unknown,
              if (values['locale'] case final locale?)
                '${strings.macEnvRegionFormat} $locale',
            ].join(' · '),
            hint: check.expected != null && check.expected == exit?.locale
                ? '${strings.macEnvRegionFormat} · ${expected(check)}'
                : expected(check),
          ),
          GuardCheckId.chrome => _CheckRow(
            status: check.status,
            title: strings.macEnvChromeLanguage,
            value: [
              if (status.chromeFollowsSystem) strings.followSystem,
              ?check.actual,
            ].join(' · '),
            hint: [
              [
                ?expected(check),
                if (state.browserCheck?.chrome != true &&
                    !state.checkingBrowser)
                  strings.macEnvBrowserUnverified,
              ].join(' · '),
              if (snapshot?.chromeManaged == true) strings.macEnvChromeManaged,
            ].where((line) => line.isNotEmpty).join('\n'),
          ),
          GuardCheckId.tun => _CheckRow(
            status: check.status,
            title: strings.tun,
            value: active == null
                ? strings.unknown
                : active.tun
                ? '${strings.enabled} · ${active.device}'
                : strings.disabled,
            hint: guarded && active?.tun != true
                ? strings.macEnvExpected(strings.turnOn)
                : null,
            action: guarded || status.network.tun || active?.tun == true
                ? null
                : TonalButton(
                    size: TonalButtonSize.compact,
                    label: strings.turnOn,
                    onPressed: writable ? onEnableTun : null,
                  ),
          ),
          GuardCheckId.aiExit => _CheckRow(
            status: check.status,
            title: strings.macEnvAiExit,
            value: !running
                ? strings.macEnvProxyInactive
                : status.network.aiChain && check.actual == null
                ? status.chainStatus(strings)
                : status.network.aiExitPending
                ? strings.servicePending
                : check.actual ?? strings.none,
            hint: status.network.aiChain ? null : strings.macEnvAiExitDesc,
          ),
          GuardCheckId.ipv6 => _CheckRow(
            status: check.status,
            title: '${strings.core} IPv6',
            value: active == null
                ? strings.unknown
                : active.ipv6Off
                ? strings.disabled
                : strings.enabled,
            hint: guarded && active?.ipv6Off != true
                ? strings.macEnvExpected(strings.turnOff)
                : null,
            action: guarded || status.network.ipv6Off || active?.ipv6Off == true
                ? null
                : TonalButton(
                    size: TonalButtonSize.compact,
                    label: strings.turnOff,
                    onPressed: writable ? onDisableIpv6 : null,
                  ),
          ),
          GuardCheckId.dns => _CheckRow(
            status: check.status,
            title: 'DNS',
            value: status.dnsLabel(strings),
            hint: check.actual,
          ),
          GuardCheckId.conflicts => _CheckRow(
            status: check.status,
            title: strings.macEnvDiagConflicts,
            value: running || check.actual == null
                ? state.proxies.summary(strings)
                : check.actual!,
            hint: state.proxies.detail(strings),
          ),
          GuardCheckId.routes => _CheckRow(
            status: check.status,
            title: strings.macEnvAiRoutes,
            value: sample == null || !sample.sampled
                ? pending
                : sample.total == 0
                ? strings.macEnvNoAiTraffic
                : [
                    '${strings.macEnvRouteProxy} ${sample.proxyCount}',
                    '${strings.macEnvRouteDirect} ${sample.directCount}',
                    '${strings.macEnvRouteRejected} ${sample.rejectedCount}',
                    if (sample.unknownCount > 0)
                      '${strings.macEnvRouteUnknown} ${sample.unknownCount}',
                  ].join(' · '),
          ),
        },
    ];
    final issues = status.issues;
    final settled = status.tone == AiGuardTone.protected;

    return _GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.checkDouble,
            title: strings.macEnvChecklist,
            trailing: [
              if (issues > 0)
                TonalChip(
                  label: strings.macEnvChecklistIssues(issues),
                  color: colors.warningContainer,
                  foregroundColor: colors.onWarningContainer,
                )
              else if (settled)
                TonalChip(
                  label: strings.macEnvChecklistPassed,
                  color: colors.successContainer,
                  foregroundColor: colors.onSuccessContainer,
                ),
            ],
          ),
          _ReviewRows(rows: rows),
        ],
      ),
    );
  }
}

class _ReviewRows extends StatefulWidget {
  const _ReviewRows({required this.rows});

  final List<_CheckRow> rows;

  @override
  State<_ReviewRows> createState() => _ReviewRowsState();
}

class _ReviewRowsState extends State<_ReviewRows> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final rows = widget.rows;
    final fold = rows
        .where((row) => row.status == GuardCheckStatus.ok && row.action == null)
        .toList();
    final passed = rows
        .where((row) => row.status == GuardCheckStatus.ok)
        .length;
    final hasFold = fold.isNotEmpty && passed < rows.length;
    final visible = [
      for (final row in rows)
        if (!hasFold || row.status != GuardCheckStatus.ok || row.action != null)
          row,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CheckGrid(rows: visible),
        if (hasFold) ...[
          const Divider(height: 1),
          Semantics(
            button: true,
            expanded: _expanded,
            child: PressSurface(
              fill: Colors.transparent,
              shape: AppShape.all(AppCorner.sm),
              onPressed: () => setState(() => _expanded = !_expanded),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  spacing: 10,
                  children: [
                    GlyphIcon(
                      AppGlyphs.checkCircle,
                      size: 17,
                      fill: 1,
                      color: colors.success,
                    ),
                    Expanded(
                      child: Text(
                        strings.macEnvPassCount(passed),
                        style: AppTextStyle.footnote.of(
                          context,
                          emphasized: true,
                        ),
                      ),
                    ),
                    Text(
                      _expanded ? strings.showLess : strings.showMore,
                      style: AppTextStyle.footnote
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                    AnimatedRotation(
                      turns: _expanded ? 0.5 : 0,
                      duration: commonDuration,
                      child: GlyphIcon(
                        AppGlyphs.chevronDown,
                        size: 15,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expanded) _CheckGrid(rows: fold),
        ],
      ],
    );
  }
}

class _CheckGrid extends StatelessWidget {
  const _CheckGrid({required this.rows});

  final List<_CheckRow> rows;

  @override
  Widget build(BuildContext context) {
    const gap = 28.0;
    final minWidth =
        _CheckRow._stackBelow * MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= minWidth * 2 + gap ? 2 : 1;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i += columns) ...[
              const Divider(height: 1),
              if (columns == 2 && i + 1 < rows.length)
                Row(
                  spacing: gap,
                  children: [
                    Expanded(child: rows[i]),
                    Expanded(child: rows[i + 1]),
                  ],
                )
              else
                rows[i],
            ],
          ],
        );
      },
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({
    required this.status,
    required this.title,
    required this.value,
    this.hint,
    this.action,
  });

  final GuardCheckStatus status;
  final String title;
  final String value;
  final String? hint;
  final Widget? action;

  static const _titleWidth = 116.0;
  static const _stackBelow = 380.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final (glyph, color) = switch (status) {
      GuardCheckStatus.ok => (AppGlyphs.checkCircle, colors.success),
      GuardCheckStatus.warning => (AppGlyphs.warning, colors.warning),
      GuardCheckStatus.error => (AppGlyphs.error, colors.error),
      GuardCheckStatus.unknown => (AppGlyphs.info, colors.outline),
    };
    final label = Text(
      title,
      style: AppTextStyle.footnote.of(context, emphasized: true),
    );
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 1,
      children: [
        Text(
          value,
          style: AppTextStyle.footnote
              .of(context)
              .toTabular
              .copyWith(
                color: status == GuardCheckStatus.unknown
                    ? colors.onSurfaceVariant
                    : null,
              ),
        ),
        if (hint case final text? when text.isNotEmpty)
          Text(
            text,
            style: AppTextStyle.caption1
                .of(context)
                .toTabular
                .copyWith(color: colors.onSurfaceVariant),
          ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          spacing: 10,
          children: [
            GlyphIcon(glyph, size: 17, fill: 1, color: color),
            if (constraints.maxWidth < _stackBelow * scale)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [label, detail],
                ),
              )
            else ...[
              SizedBox(width: _titleWidth * scale, child: label),
              Expanded(child: detail),
            ],
            ?action,
          ],
        ),
      ),
    );
  }
}
