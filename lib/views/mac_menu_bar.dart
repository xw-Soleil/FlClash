import 'dart:async';

import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/common/tray.dart';
import 'package:fl_clash/providers/config.dart';
import 'package:fl_clash/providers/state.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class MacMenuBarSettings extends ConsumerStatefulWidget {
  const MacMenuBarSettings({super.key});

  @override
  ConsumerState<MacMenuBarSettings> createState() => _MacMenuBarSettingsState();
}

class _MacMenuBarSettingsState extends ConsumerState<MacMenuBarSettings> {
  static const _channel = MethodChannel('$packageName/menuBar');
  late Future<bool?> _position = _check();
  Timer? _settle;
  late final AppLifecycleListener _listener;

  Future<bool?> _check() async {
    try {
      return await _channel.invokeMethod<bool>('iconOnScreen');
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  void _refresh() {
    final position = _check();
    setState(() {
      _position = position;
    });
  }

  void _afterLayout() {
    _settle?.cancel();
    _settle = Timer(const Duration(milliseconds: 450), _refresh);
  }

  @override
  void initState() {
    super.initState();
    _listener = AppLifecycleListener(onResume: _afterLayout);
  }

  @override
  void dispose() {
    _settle?.cancel();
    _listener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final labels = context.appLocalizations;
    ref.listen(
      appSettingProvider.select((s) => (s.showTrayTitle, s.monochromeTrayIcon)),
      (_, _) => _afterLayout(),
    );
    final icon = ref.watch(
      trayStateProvider.select(
        (state) => (
          status: MacTrayStatus.of(state),
          monochrome: state.monochromeTrayIcon,
          speed: state.showTrayTitle,
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListHeader(
          title: labels.macMenuBar,
          actions: [
            IconButtonData(
              glyph: AppGlyphs.refresh,
              tooltip: labels.macMenuBarCheck,
              onPressed: _refresh,
            ),
          ],
        ),
        generateGroup([
          ConfigToggleItem(
            title: (l) => l.speedStatistics,
            leading: const GlyphIcon(AppGlyphs.speed),
            selector: appSettingProvider.select((state) => state.showTrayTitle),
            onChanged: (ref, value) => ref
                .read(appSettingProvider.notifier)
                .update((state) => state.copyWith(showTrayTitle: value)),
          ),
          ConfigToggleItem(
            title: (l) => l.monochromeIcon,
            leading: Image.asset(
              icon.status.asset(icon.monochrome),
              width: 22,
              height: 22,
              color: icon.monochrome ? context.colorScheme.onSurface : null,
              excludeFromSemantics: true,
            ),
            selector: appSettingProvider.select(
              (state) => state.monochromeTrayIcon,
            ),
            onChanged: (ref, value) => ref
                .read(appSettingProvider.notifier)
                .update((state) => state.copyWith(monochromeTrayIcon: value)),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            children: [
              for (final status in MacTrayStatus.values)
                if (status != MacTrayStatus.safe || status == icon.status)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 5,
                    children: [
                      Image.asset(
                        status.asset(icon.monochrome),
                        width: 18,
                        height: 18,
                        color: icon.monochrome
                            ? context.colorScheme.onSurface
                            : null,
                        excludeFromSemantics: true,
                      ),
                      Flexible(
                        child: Text(
                          status.label(labels),
                          style: AppTextStyle.footnote
                              .of(context)
                              .copyWith(
                                color: status == icon.status
                                    ? context.colorScheme.primary
                                    : context.colorScheme.onSurfaceVariant,
                              ),
                        ),
                      ),
                    ],
                  ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: FutureBuilder<bool?>(
            future: _position,
            builder: (context, snapshot) {
              final hidden = snapshot.data == false;
              final unknown =
                  snapshot.connectionState == ConnectionState.done &&
                  snapshot.data == null;
              final message = [
                if (hidden) ...[
                  labels.macMenuBarOffscreen,
                  if (icon.speed) labels.macMenuBarCompact,
                ] else ...[
                  if (unknown) labels.macMenuBarUnknown,
                  labels.macMenuBarHint,
                ],
              ].join(' ');
              return Text(
                message,
                style: AppTextStyle.footnote
                    .of(context)
                    .copyWith(
                      color: hidden
                          ? context.colorScheme.warning
                          : context.colorScheme.onSurfaceVariant,
                    ),
              );
            },
          ),
        ),
      ],
    );
  }
}
