import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:rust_api/tray.dart';

import 'app_localizations.dart';
import 'l10n_labels.dart';
import 'app_ports.dart';
import 'constant.dart';
import 'keyboard.dart';
import 'provider_reader.dart';
import 'system.dart';
import 'window.dart';

enum MacTrayStatus {
  stopped,
  running,
  systemProxy,
  tun,
  both,
  safe;

  static MacTrayStatus resolve({
    required bool running,
    required bool systemProxy,
    required bool tun,
    required bool safeMode,
  }) {
    if (safeMode) return MacTrayStatus.safe;
    if (!running) return MacTrayStatus.stopped;
    return switch ((systemProxy, tun)) {
      (true, true) => MacTrayStatus.both,
      (true, false) => MacTrayStatus.systemProxy,
      (false, true) => MacTrayStatus.tun,
      (false, false) => MacTrayStatus.running,
    };
  }

  static MacTrayStatus of(TrayState state) => resolve(
    running: state.isStart && !state.suspended,
    systemProxy: state.systemProxy,
    tun: state.tunEnable,
    safeMode: state.safeMode,
  );

  String label(AppLocalizations labels) => switch (this) {
    stopped => labels.notRunning,
    running => labels.running,
    systemProxy => labels.systemProxy,
    tun => labels.tun,
    both => '${labels.systemProxy} + ${labels.tun}',
    safe => labels.safeMode,
  };

  String asset(bool monochrome) {
    if (this == stopped || this == safe) {
      final directory = monochrome ? 'macos' : 'unix';
      return 'assets/images/tray/$directory/status_${this == safe ? 4 : 1}.png';
    }
    final suffix = monochrome ? '' : '_color';
    return 'assets/images/tray/macos/status_$name$suffix.png';
  }
}

class AppTray implements TrayPort {
  static AppTray? _instance;

  final bool isMacOS;
  final bool isWindows;

  bool _isShutDown = false;

  AppTray._internal({required this.isMacOS, required this.isWindows});

  factory AppTray() {
    _instance ??= AppTray._internal(
      isMacOS: system.isMacOS,
      isWindows: system.isWindows,
    );
    return _instance!;
  }

  @visibleForTesting
  factory AppTray.forPlatform({
    required bool isMacOS,
    required bool isWindows,
  }) {
    return AppTray._internal(isMacOS: isMacOS, isWindows: isWindows);
  }

  bool _isTemplate(bool monochrome) => isMacOS && monochrome;

  String getTrayIcon({
    required bool isStart,
    required bool tunEnable,
    required bool safeMode,
    bool systemProxy = false,
    bool monochrome = true,
  }) {
    if (isMacOS) {
      return MacTrayStatus.resolve(
        running: isStart,
        systemProxy: systemProxy,
        tun: tunEnable,
        safeMode: safeMode,
      ).asset(monochrome);
    }
    final status = safeMode
        ? 4
        : !isStart
        ? 1
        : tunEnable
        ? 3
        : 2;
    return isWindows
        ? 'assets/images/tray/windows/status_$status.ico'
        : 'assets/images/tray/unix/status_$status.png';
  }

  String _toolTip(TrayState state) {
    final labels = currentAppLocalizations;
    if (state.safeMode) return labels.safeModeAppTitle(appDisplayName);
    if (!isMacOS) return appDisplayName;
    final status = MacTrayStatus.of(state);
    return [
      appDisplayName,
      if (state.suspended)
        labels.suspended
      else ...[
        if (state.isStart && status != MacTrayStatus.running) labels.running,
        status.label(labels),
      ],
    ].join(' · ');
  }

  @override
  Future<void> shutdown() async {
    _isShutDown = true;
    // Removing a status item makes macOS forget where the user dragged it in
    // the menu bar; one that goes away with the process keeps its place.
    if (isMacOS) {
      return;
    }
    await Tray.instance.hide();
  }

  @override
  Future<void> update({
    required TrayState trayState,
    required Traffic traffic,
    required ProviderReader read,
  }) async {
    if (_isShutDown) {
      return;
    }
    await Tray.instance.show(
      TraySpec(
        icon: TrayIcon.asset(
          getTrayIcon(
            isStart: trayState.isStart && !trayState.suspended,
            tunEnable: trayState.tunEnable,
            systemProxy: trayState.systemProxy,
            safeMode: trayState.safeMode,
            monochrome: trayState.monochromeTrayIcon,
          ),
          isTemplate: _isTemplate(trayState.monochromeTrayIcon),
          size: isMacOS ? 18 : 16,
        ),
        toolTip: _toolTip(trayState),
        menu: _buildMenu(trayState: trayState, read: read),
      ),
    );
    await updateTitle(showTrayTitle: trayState.showTrayTitle, traffic: traffic);
  }

  Future<void> updateTitle({
    required bool showTrayTitle,
    required Traffic traffic,
  }) async {
    if (_isShutDown || !isMacOS) {
      return;
    }
    await Tray.instance.setTitle(showTrayTitle ? traffic.trayTitle : '');
  }

  List<TrayMenuItem> _buildMenu({
    required TrayState trayState,
    required ProviderReader read,
  }) {
    final commonAction = read(commonActionProvider.notifier);
    final systemAction = read(systemActionProvider.notifier);
    final setupAction = read(setupActionProvider.notifier);
    final appLocalizations = currentAppLocalizations;
    String? shortcut(HotAction action) => _shortcut(trayState, action);
    final showItem = TrayMenuAction(
      label: appLocalizations.show,
      detail: shortcut(HotAction.view),
      onSelected: () {
        window?.show();
      },
    );
    final exitItem = TrayMenuAction(
      label: appLocalizations.exit,
      detail: shortcut(HotAction.exit),
      onSelected: () {
        systemAction.requestUserExit();
      },
    );

    return [
      showItem,
      TrayMenuCheckbox(
        label: trayState.isStart
            ? appLocalizations.stop
            : appLocalizations.start,
        checked: false,
        detail: shortcut(HotAction.start),
        onSelected: commonAction.toggleRunning,
      ),
      const TrayMenuSeparator(),
      if (trayState.isStart) ...[
        TrayMenuCheckbox(
          label: appLocalizations.tun,
          checked: trayState.tunEnable,
          enabled: !trayState.tunLocked && !trayState.safeMode,
          detail: trayState.tunLocked
              ? appLocalizations.macEnvKeptByGuard
              : shortcut(HotAction.tun),
          onSelected: systemAction.updateTun,
        ),
        TrayMenuCheckbox(
          label: appLocalizations.systemProxy,
          checked: trayState.systemProxy,
          detail: shortcut(HotAction.proxy),
          onSelected: systemAction.updateSystemProxy,
        ),
        const TrayMenuSeparator(),
      ],
      for (final mode in Mode.values)
        TrayMenuCheckbox(
          label: mode.label,
          checked: mode == trayState.mode,
          detail: shortcut(switch (mode) {
            Mode.rule => HotAction.ruleMode,
            Mode.global => HotAction.globalMode,
            Mode.direct => HotAction.directMode,
          }),
          onSelected: () {
            setupAction.changeMode(mode);
          },
        ),
      const TrayMenuSeparator(),
      if (isMacOS) ..._buildGroupMenu(trayState: trayState, read: read),
      if (isMacOS)
        TrayMenuSubmenu(
          label: appLocalizations.macMenuBar,
          items: [
            TrayMenuCheckbox(
              label: appLocalizations.speedStatistics,
              checked: trayState.showTrayTitle,
              onSelected: commonAction.updateSpeedStatistics,
            ),
            TrayMenuCheckbox(
              label: appLocalizations.monochromeIcon,
              checked: trayState.monochromeTrayIcon,
              onSelected: commonAction.updateMonochromeTrayIcon,
            ),
          ],
        ),
      TrayMenuCheckbox(
        label: appLocalizations.autoLaunch,
        checked: trayState.autoLaunch,
        onSelected: systemAction.updateAutoLaunch,
      ),
      TrayMenuAction(
        label: appLocalizations.copyEnvVar,
        detail: shortcut(HotAction.copyEnv),
        onSelected: systemAction.copyProxyEnv,
      ),
      const TrayMenuSeparator(),
      exitItem,
    ];
  }

  String? _shortcut(TrayState trayState, HotAction action) {
    final hotKey = trayState.hotKeys[action];
    final key = hotKey?.key;
    if (hotKey == null || key == null) {
      return null;
    }
    return ShortcutLabels(
      isMacOS: isMacOS,
      isWindows: isWindows,
    ).text(hotKey.modifiers, key);
  }

  String? _delayText(int? delay) {
    if (delay == null) {
      return null;
    }
    return delay > 0
        ? '$delay'
        : delayFailureText(delay, currentAppLocalizations);
  }

  List<TrayMenuItem> _buildGroupMenu({
    required TrayState trayState,
    required ProviderReader read,
  }) {
    if (trayState.groups.isEmpty) {
      return const [];
    }
    final delays = read(trayDelaysProvider);
    final proxiesAction = read(proxiesActionProvider.notifier);
    return [
      TrayMenuSubmenu(
        label: currentAppLocalizations.proxyGroup,
        detail: trayState.groups.length.toString(),
        items: [
          TrayMenuAction(
            label: HotAction.delayTest.label,
            detail: _shortcut(trayState, HotAction.delayTest),
            onSelected: () {
              proxiesAction.delayTestGroups(trayState.groups);
            },
          ),
          const TrayMenuSeparator(),
          for (final group in trayState.groups)
            _buildGroupSubmenu(
              group,
              selectedName: read(selectedProxyNameProvider(group.name)),
              delays: delays[group.name] ?? const {},
              onSelected: (proxyName) {
                proxiesAction.changeProxy(
                  groupName: group.name,
                  proxyName: proxyName,
                );
              },
            ),
        ],
      ),
    ];
  }

  TrayMenuSubmenu _buildGroupSubmenu(
    Group group, {
    required String? selectedName,
    required Map<String, int> delays,
    required void Function(String proxyName) onSelected,
  }) {
    return TrayMenuSubmenu(
      label: group.name,
      detail: _delayText(delays[selectedName]),
      items: [
        for (final proxy in group.all)
          TrayMenuCheckbox(
            label: proxy.name,
            checked: selectedName == proxy.name,
            detail: _delayText(delays[proxy.name]),
            onSelected: () {
              onSelected(proxy.name);
            },
          ),
      ],
    );
  }
}

final appTray = system.isDesktop ? AppTray() : null;
