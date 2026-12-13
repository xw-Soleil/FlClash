part of '../mac_environment_widgets.dart';

class GuardServiceCard extends StatefulWidget {
  const GuardServiceCard({super.key, required this.writable});

  final bool writable;

  @override
  State<GuardServiceCard> createState() => _GuardServiceCardState();
}

class _GuardServiceCardState extends State<GuardServiceCard> {
  EnvironmentServiceStatus? _status;
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    if (widget.writable) unawaited(_refresh());
  }

  @override
  void didUpdateWidget(GuardServiceCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.writable && !oldWidget.writable) unawaited(_refresh());
  }

  Future<void> _refresh({Future<void> Function()? action}) async {
    if (_busy || !widget.writable) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      if (action != null) await action();
    } on Exception {
      _failed = true;
    } finally {
      final updated = await MacEnvironmentService.status();
      if (mounted) {
        setState(() {
          _status = updated;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.appLocalizations;
    if (!widget.writable) {
      return _GuardCard(
        child: _SectionHeader(
          glyph: AppGlyphs.clock,
          title: strings.macEnvDaemon,
          subtitle: strings.safeMode,
        ),
      );
    }
    final status = _status;
    final subtitle = switch (status) {
      null => strings.loading,
      EnvironmentServiceStatus.disabled => strings.macEnvDaemonOff,
      EnvironmentServiceStatus.pending => strings.macEnvDaemonPending,
      EnvironmentServiceStatus.enabled => strings.macEnvDaemonActive,
      EnvironmentServiceStatus.unsigned => strings.macEnvDaemonSigned,
      EnvironmentServiceStatus.unsupported => strings.macEnvDaemonVersion,
      EnvironmentServiceStatus.disconnected ||
      EnvironmentServiceStatus.unavailable => strings.macEnvDaemonFailed,
    };
    final registered =
        status == EnvironmentServiceStatus.enabled ||
        status == EnvironmentServiceStatus.pending ||
        status == EnvironmentServiceStatus.disconnected;
    return _GuardCard(
      child: _SectionHeader(
        glyph: AppGlyphs.clock,
        title: strings.macEnvDaemon,
        subtitle: _failed ? strings.macEnvDaemonFailed : subtitle,
        trailing: [
          if (status == EnvironmentServiceStatus.pending)
            TonalButton(
              size: TonalButtonSize.compact,
              glyph: AppGlyphs.settings,
              label: strings.settings,
              onPressed: _busy
                  ? null
                  : () => unawaited(
                      _refresh(action: MacEnvironmentService.openSettings),
                    ),
            ),
          if (registered || status == EnvironmentServiceStatus.disabled)
            TonalButton(
              size: TonalButtonSize.compact,
              label: registered ? strings.remove : strings.macEnvDaemonRegister,
              onPressed: _busy
                  ? null
                  : () => unawaited(
                      _refresh(
                        action: () =>
                            MacEnvironmentService.setRegistered(!registered),
                      ),
                    ),
            ),
          if (status != EnvironmentServiceStatus.unsigned &&
              status != EnvironmentServiceStatus.unsupported)
            TonalButton(
              size: TonalButtonSize.compact,
              glyph: AppGlyphs.refresh,
              label: _busy ? strings.loading : strings.macEnvRecheck,
              onPressed: _busy ? null : () => unawaited(_refresh()),
            ),
        ],
      ),
    );
  }
}
