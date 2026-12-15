part of '../mac_environment_widgets.dart';

class GuardHomeZoneCard extends StatelessWidget {
  const GuardHomeZoneCard({
    super.key,
    required this.zone,
    required this.onEdit,
  });

  final String? zone;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    return _GuardCard(
      child: Row(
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
                          .copyWith(color: colors.onSurfaceVariant),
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
      ),
    );
  }
}

class RegionPresetsCard extends StatelessWidget {
  const RegionPresetsCard({
    super.key,
    required this.state,
    required this.writable,
    required this.onApplyRegion,
    required this.onChangeChromeMode,
    required this.onSelectProfile,
  });

  final MacEnvironmentState state;
  final bool writable;
  final ValueChanged<EnvironmentRegion> onApplyRegion;
  final ValueChanged<ChromeLanguageMode> onChangeChromeMode;
  final ValueChanged<String?> onSelectProfile;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final snapshot = state.snapshot;
    final mode = state.prefs.chromeLanguageMode;
    return _GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 16,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.proxies,
            title: strings.macEnvManualPreset,
            subtitle: strings.macEnvManualPresetDesc,
          ),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 780
                  ? 4
                  : constraints.maxWidth >= 550
                  ? 3
                  : constraints.maxWidth >= 340
                  ? 2
                  : 1;
              return _CardGrid(
                columns: cols,
                spacing: 10,
                children: [
                  for (final preset in EnvironmentRegion.values)
                    _RegionPresetTile(
                      region: preset,
                      selected:
                          snapshot?.targetTimezone == preset.timezone &&
                          snapshot?.targetCountryCode == preset.countryCode,
                      enabled: writable && !state.busy,
                      onPressed: () => onApplyRegion(preset),
                    ),
                ],
              );
            },
          ),
          _Block(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 12,
              children: [
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    Text(
                      strings.macEnvChromeMode,
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                    if (snapshot?.chromeManaged == true)
                      Text(
                        'ForcedLanguages · ${(snapshot!.values['chromePolicy'] as List).join(', ')}',
                        style: AppTextStyle.subheadline.of(context),
                      )
                    else
                      SegmentedControl<ChromeLanguageMode>(
                        size: TonalButtonSize.compact,
                        value: mode,
                        onChanged: state.busy ? (_) {} : onChangeChromeMode,
                        segments: [
                          (
                            ChromeLanguageMode.policy,
                            strings.macEnvChromePolicy,
                          ),
                          (
                            ChromeLanguageMode.profile,
                            strings.macEnvChromeProfileMode,
                          ),
                        ],
                      ),
                  ],
                ),
                Text(
                  snapshot?.chromeManaged == true
                      ? strings.macEnvChromeManaged
                      : strings.macEnvChromeGuide,
                  style: AppTextStyle.footnote
                      .of(context)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
                if (mode == ChromeLanguageMode.profile ||
                    snapshot?.chromeManaged == true)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        strings.macEnvProfile,
                        style: AppTextStyle.footnote
                            .of(context)
                            .copyWith(color: colors.onSurfaceVariant),
                      ),
                      Chip(
                        label: strings.none,
                        selected: state.profile == null,
                        onPressed: state.busy
                            ? null
                            : () => onSelectProfile(null),
                      ),
                      for (final profile in state.profiles)
                        Chip(
                          label: profile,
                          selected: state.profile == profile,
                          onPressed: state.busy
                              ? null
                              : () => onSelectProfile(profile),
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

class _RegionPresetTile extends StatelessWidget {
  const _RegionPresetTile({
    required this.region,
    required this.selected,
    required this.enabled,
    required this.onPressed,
  });

  final EnvironmentRegion region;
  final bool selected;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final base = SurfaceLevel.block.colorOf(colors);
    final shape = AppShape.all(AppCorner.md);
    return DecoratedBox(
      decoration: ShapeDecoration(color: base, shape: shape),
      child: PressSurface(
        fill: Colors.transparent,
        shape: shape,
        selected: selected,
        onPressed: enabled ? onPressed : null,
        childFills: true,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [
              Row(
                spacing: 6,
                children: [
                  Expanded(
                    child: Text(
                      region.label(strings),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.subheadline.of(
                        context,
                        emphasized: true,
                      ),
                    ),
                  ),
                  if (selected)
                    const SelectionBadge(size: 18)
                  else
                    Text(
                      region.code,
                      style: AppTextStyle.caption1
                          .of(context)
                          .copyWith(color: colors.onSurfaceVariant),
                    ),
                ],
              ),
              Text(
                '${region.timezone} · ${region.language}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.caption1
                    .of(context)
                    .copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class SystemDnsCard extends StatelessWidget {
  const SystemDnsCard({
    super.key,
    required this.state,
    required this.writable,
    required this.onSelectService,
    required this.onConfigureDns,
    required this.onTestDns,
    required this.onRestoreService,
  });

  final MacEnvironmentState state;
  final bool writable;
  final ValueChanged<String> onSelectService;
  final void Function(String service, List<String> dns) onConfigureDns;
  final VoidCallback onTestDns;
  final ValueChanged<String> onRestoreService;

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    final service = state.selectedService;
    final dns = state.dns;
    final canRestore =
        writable &&
        !state.busy &&
        service != null &&
        (state.snapshot?.journal.original.containsKey('dns:$service') ?? false);

    return _GuardCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          _SectionHeader(
            glyph: AppGlyphs.dns,
            title: strings.macEnvSystemDns,
            subtitle: strings.macEnvDnsProbeHint,
            trailing: [
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.edit,
                label: strings.macEnvConfigureDns,
                onPressed:
                    writable && !state.busy && service != null && dns != null
                    ? () => onConfigureDns(service, dns)
                    : null,
              ),
              TonalButton(
                size: TonalButtonSize.compact,
                glyph: AppGlyphs.radar,
                label: strings.macEnvTestDns,
                onPressed: !state.busy && dns != null ? onTestDns : null,
              ),
              if (canRestore)
                TonalButton(
                  size: TonalButtonSize.compact,
                  glyph: AppGlyphs.undo,
                  label: strings.macEnvRestoreService,
                  onPressed: () => onRestoreService(service),
                ),
            ],
          ),
          if (state.services.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final item in state.services)
                  Chip(
                    label: item,
                    selected: item == service,
                    onPressed: state.busy ? null : () => onSelectService(item),
                  ),
              ],
            )
          else
            Text(
              '${strings.macEnvService}: ${strings.none}',
              style: AppTextStyle.footnote
                  .of(context)
                  .copyWith(color: colors.onSurfaceVariant),
            ),
          _Block(
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  strings.macEnvCurrentDns,
                  style: AppTextStyle.footnote
                      .of(context, emphasized: true)
                      .copyWith(color: colors.onSurfaceVariant),
                ),
                if (dns == null)
                  TonalChip(
                    label: strings.unknown,
                    color: SurfaceLevel.inset.colorOf(colors),
                    foregroundColor: colors.onSurfaceVariant,
                  )
                else if (dns.isEmpty)
                  TonalChip(
                    label: strings.auto,
                    color: SurfaceLevel.inset.colorOf(colors),
                    foregroundColor: colors.onSurface,
                  )
                else
                  for (final server in dns)
                    TonalChip(
                      label: server,
                      color: SurfaceLevel.inset.colorOf(colors),
                      foregroundColor: colors.onSurface,
                    ),
              ],
            ),
          ),
          if (state.results.isNotEmpty)
            Column(
              spacing: 8,
              children: [
                for (final result in state.results)
                  DecoratedBox(
                    decoration: ShapeDecoration(
                      color: SurfaceLevel.block.colorOf(colors),
                      shape: AppShape.all(AppCorner.md),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        spacing: 10,
                        children: [
                          _StatusDot(
                            result.error == null
                                ? colors.success
                                : colors.error,
                          ),
                          Text(
                            result.server.isEmpty
                                ? strings.system
                                : result.server,
                            style: AppTextStyle.footnote.of(
                              context,
                              emphasized: true,
                            ),
                          ),
                          Expanded(
                            child: Text(
                              result.error ?? result.answers.join(', '),
                              textAlign: TextAlign.end,
                              style: AppTextStyle.footnote
                                  .of(context)
                                  .toTabular
                                  .copyWith(
                                    color: result.error == null
                                        ? colors.onSurfaceVariant
                                        : colors.error,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}
