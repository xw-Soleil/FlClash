part of '../mac_environment_widgets.dart';

class _ProcessList extends ConsumerStatefulWidget {
  const _ProcessList({
    required this.items,
    required this.busy,
    required this.hint,
  });

  final List<MacProcess> items;
  final bool busy;
  final String hint;

  @override
  ConsumerState<_ProcessList> createState() => _ProcessListState();
}

class _ProcessListState extends ConsumerState<_ProcessList> {
  static const _limit = 3;
  bool _expanded = false;

  Future<void> _quit(MacProcess process) async {
    final strings = context.appLocalizations;
    final confirmed = await dialogs.showMessage(
      context: context,
      title: '${strings.macEnvForceQuit} · ${process.label}',
      message: TextSpan(
        text: [
          'PID ${process.pid}',
          process.path,
          '',
          strings.macEnvQuitWarning,
        ].join('\n'),
      ),
      destructive: true,
      confirmText: strings.macEnvForceQuit,
    );
    if (!mounted || confirmed != true) return;
    await ref.read(macEnvironmentProvider.notifier).forceQuitProcess(process);
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    final items = widget.items;
    final readOnly = ref.watch(safeModeProvider);
    final detail = AppTextStyle.footnote
        .of(context)
        .copyWith(color: context.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        Text(widget.hint, style: detail),
        for (final process in _expanded ? items : items.take(_limit))
          _Block(
            child: LayoutBuilder(
              key: ValueKey(process),
              builder: (context, constraints) {
                final fallback = GlyphIcon(
                  process.helper ? AppGlyphs.proxies : AppGlyphs.iconTile,
                  size: 22,
                  color: context.colorScheme.onSurfaceVariant,
                );
                final bundle = process.bundle;
                final info = Row(
                  spacing: 10,
                  children: [
                    SizedBox.square(
                      dimension: 30,
                      child: bundle == null
                          ? Center(child: fallback)
                          : OwnPackageIcon(
                              packageName: bundle,
                              size: 30,
                              builder: (_, icon) =>
                                  icon ?? Center(child: fallback),
                            ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 4,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                process.helper
                                    ? strings.macEnvProxyHelpers(process.label)
                                    : process.label,
                                style: AppTextStyle.subheadline.of(
                                  context,
                                  emphasized: true,
                                ),
                              ),
                              if (process.pid > 0)
                                Text(
                                  'PID ${process.pid}',
                                  style: detail.toTabular,
                                ),
                              if (readOnly || !process.canQuit)
                                Text(
                                  strings.macEnvReadOnlyProcess,
                                  style: detail,
                                ),
                            ],
                          ),
                          Text(process.path, style: detail),
                        ],
                      ),
                    ),
                  ],
                );
                final controls = Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (process.path.startsWith('/'))
                      TonalButton(
                        size: TonalButtonSize.compact,
                        glyph: AppGlyphs.openExternal,
                        label: strings.macEnvReveal,
                        onPressed: widget.busy
                            ? null
                            : () => unawaited(
                                ref
                                    .read(macEnvironmentProvider.notifier)
                                    .revealProcess(process),
                              ),
                      ),
                    if (!readOnly && process.canQuit)
                      TonalButton(
                        size: TonalButtonSize.compact,
                        glyph: AppGlyphs.close,
                        label: strings.macEnvForceQuit,
                        onPressed: widget.busy
                            ? null
                            : () => unawaited(_quit(process)),
                      ),
                  ],
                );
                if (constraints.maxWidth <
                    600 * MediaQuery.textScalerOf(context).scale(1)) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [info, controls],
                  );
                }
                return Row(
                  spacing: 12,
                  children: [
                    Expanded(child: info),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth / 2,
                      ),
                      child: controls,
                    ),
                  ],
                );
              },
            ),
          ),
        if (items.length > _limit)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TonalButton(
              size: TonalButtonSize.compact,
              label: _expanded
                  ? strings.showLess
                  : '${strings.showMore} · ${items.length - _limit}',
              onPressed: () => setState(() => _expanded = !_expanded),
            ),
          ),
      ],
    );
  }
}
