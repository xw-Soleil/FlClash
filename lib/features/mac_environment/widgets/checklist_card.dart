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
    required this.onPickAiExit,
  });

  final MacEnvironmentState state;
  final AiGuardStatus status;
  final bool running;
  final bool writable;
  final VoidCallback onEnableTun;
  final VoidCallback onDisableIpv6;
  final VoidCallback onPickAiExit;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final snapshot = state.snapshot;
    final values = snapshot?.values ?? const <String, Object?>{};
    final sample = state.observation?.routeSample;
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
    final exitText = status.exit == GuardExitState.resolving
        ? strings.servicePending
        : status.exitText(strings);

    final rows = [
      for (final check in status.checks)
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
                strings.macEnvBasis('$exitLabel $ip')
              else if (values['autoTimezone'] == true)
                '${strings.macEnvAutoZone}: ${strings.enabled}',
            ].join(' · '),
          ),
          GuardCheckId.language => _CheckRow(
            status: check.status,
            title: strings.language,
            value: [
              check.actual ?? strings.unknown,
              ?values['locale']?.toString(),
            ].join(' · '),
            hint: expected(check),
          ),
          GuardCheckId.chrome => _CheckRow(
            status: check.status,
            title: strings.macEnvChromeLanguage,
            value: [
              if (status.chromeFollowsSystem) strings.followSystem,
              ?check.actual,
            ].join(' · '),
            hint: expected(check),
          ),
          GuardCheckId.tun => _CheckRow(
            status: check.status,
            title: strings.tun,
            value: status.network.tun ? strings.enabled : strings.disabled,
            hint: guarded
                ? strings.macEnvKeptByGuard
                : status.network.tun || !running
                ? null
                : status.network.systemProxy
                ? strings.macEnvViaSystemProxy
                : strings.macEnvNotCaptured,
            action: status.network.tun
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
            value: check.actual ?? strings.macEnvAiExitBlocked,
            hint: strings.macEnvAiExitDesc,
            action: TonalButton(
              size: TonalButtonSize.compact,
              label: strings.macEnvAiExitPick,
              onPressed: onPickAiExit,
            ),
          ),
          GuardCheckId.ipv6 => _CheckRow(
            status: check.status,
            title: 'IPv6',
            value: status.network.ipv6Off ? strings.disabled : strings.enabled,
            hint: guarded ? strings.macEnvKeptByGuard : null,
            action: status.network.ipv6Off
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
            value: switch (status.dnsOwner) {
              GuardDnsOwner.tun => strings.macEnvDnsByTun,
              GuardDnsOwner.otherTun => strings.macEnvDnsByOtherTun,
              GuardDnsOwner.system => strings.macEnvDnsSystem,
            },
            hint:
                check.actual ??
                (guarded && running ? strings.macEnvDnsGuarded : null),
          ),
          GuardCheckId.conflicts => _CheckRow(
            status: check.status,
            title: strings.macEnvDiagConflicts,
            value: switch (check.actual) {
              null => strings.none,
              final apps when running => strings.macEnvConflictsDesc(apps),
              final apps => apps,
            },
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
                  ].join(' · '),
          ),
        },
    ];
    final issues = status.issues;
    final settled = status.checks.every(
      (check) => check.status == GuardCheckStatus.ok,
    );

    return _ElevatedCard(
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
          _Block(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                for (final (index, row) in rows.indexed) ...[
                  if (index > 0)
                    const Padding(
                      padding: EdgeInsetsDirectional.only(start: 44),
                      child: Divider(),
                    ),
                  row,
                ],
              ],
            ),
          ),
        ],
      ),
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

  static const _titleWidth = 148.0;
  static const _stackBelow = 460.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorScheme;
    final (glyph, color) = switch (status) {
      GuardCheckStatus.ok => (AppGlyphs.checkCircle, colors.success),
      GuardCheckStatus.warning => (AppGlyphs.warning, colors.warning),
      GuardCheckStatus.error => (AppGlyphs.error, colors.error),
      GuardCheckStatus.unknown => (AppGlyphs.info, colors.outline),
    };
    final label = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: AppTextStyle.subheadline.of(context, emphasized: true),
    );
    final detail = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 1,
      children: [
        Text(
          value,
          style: AppTextStyle.subheadline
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
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          spacing: 12,
          children: [
            GlyphIcon(glyph, size: 18, fill: 1, color: color),
            if (constraints.maxWidth < _stackBelow)
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [label, detail],
                ),
              )
            else ...[
              SizedBox(width: _titleWidth, child: label),
              Expanded(child: detail),
            ],
            ?action,
          ],
        ),
      ),
    );
  }
}
