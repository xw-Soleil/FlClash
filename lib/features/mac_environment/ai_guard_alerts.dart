import 'dart:async';

import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/mac_environment/ai_chain_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:prism_ui/banner.dart';

typedef GuardAlert = ({String text, BannerLevel level});

enum _Signal {
  enabled,
  running,
  exit,
  availability,
  front,
  chain,
  tun,
  proxy,
  ipv6,
  dns,
  system,
  browser,
  conflicts,
  direct,
  claude,
  chatgpt,
}

enum _Availability { ready, blocked, unavailable, missingTun }

class GuardAlertMonitor {
  final _last = <_Signal, Object>{};
  final _pending = <_Signal, GuardAlert>{};

  bool get hasChanges => _pending.isNotEmpty;

  void _record(
    _Signal key,
    Object value,
    String text, {
    BannerLevel level = BannerLevel.info,
    bool warnOnFirst = false,
  }) {
    final previous = _last[key];
    if (previous == value) return;
    _last[key] = value;
    if (previous == null && !warnOnFirst) return;
    final prior = _pending[key];
    if (prior?.level == BannerLevel.error && level != BannerLevel.error) {
      _pending[key] = (
        text: '${prior!.text} · $text',
        level: BannerLevel.error,
      );
    } else {
      _pending[key] = (text: text, level: level);
    }
  }

  void update({
    required bool running,
    required GuardNetworkChecks network,
    required MacEnvironmentState state,
    AiChain? chain,
    int? activeIndex,
    int? profileId,
  }) {
    final s = currentAppLocalizations;
    String toggle(String label, bool value) =>
        '$label · ${value ? s.enabled : s.disabled}';
    if (!network.guarded || !running) {
      if (_last[_Signal.enabled] != network.guarded ||
          (network.guarded && _last[_Signal.running] != running)) {
        _pending.clear();
      }
      _last.removeWhere(
        (key, _) => key != _Signal.enabled && key != _Signal.running,
      );
    }
    _record(
      _Signal.enabled,
      network.guarded,
      toggle(s.macEnvTitle, network.guarded),
      level: network.guarded ? BannerLevel.info : BannerLevel.warning,
    );
    if (!network.guarded) {
      _last.remove(_Signal.running);
      return;
    }
    _record(
      _Signal.running,
      running,
      running ? '${s.core} · ${s.running}' : s.macEnvCoreStopped,
      level: running ? BannerLevel.info : BannerLevel.error,
    );
    if (!running) return;

    _record(
      _Signal.tun,
      network.tun,
      toggle('TUN', network.tun),
      level: network.tun ? BannerLevel.info : BannerLevel.error,
    );
    _record(
      _Signal.proxy,
      network.systemProxy,
      toggle(s.systemProxy, network.systemProxy),
    );
    _record(
      _Signal.ipv6,
      network.ipv6Off,
      toggle('IPv6', !network.ipv6Off),
      level: network.ipv6Off ? BannerLevel.info : BannerLevel.warning,
    );
    _record(
      _Signal.chain,
      network.aiChain,
      toggle(s.aiChainTitle, network.aiChain),
    );
    if (!network.aiChain) _last.remove(_Signal.front);
    if (!network.aiExitPending) {
      final status = network.aiChainTunMissing
          ? _Availability.missingTun
          : network.aiChainUnavailable
          ? _Availability.unavailable
          : network.aiExit == null
          ? _Availability.blocked
          : _Availability.ready;
      _record(
        _Signal.availability,
        status,
        switch (status) {
          _Availability.ready => s.macEnvExitReady,
          _Availability.blocked =>
            network.aiChain ? s.aiChainBlocked : s.macEnvAiExitBlocked,
          _Availability.missingTun => s.aiChainTunMissing,
          _Availability.unavailable => s.aiChainUnavailable,
        },
        level: status == _Availability.ready
            ? BannerLevel.info
            : BannerLevel.error,
        warnOnFirst:
            status == _Availability.missingTun ||
            status == _Availability.unavailable,
      );
      if (network.aiExit != null) {
        _record(
          _Signal.exit,
          chain?.exit ?? (profileId, network.aiExit),
          s.macEnvExitChanged,
        );
        if (chain != null &&
            activeIndex != null &&
            activeIndex >= 0 &&
            activeIndex < chain.fronts.length) {
          _record(
            _Signal.front,
            chain.fronts[activeIndex],
            s.macEnvFrontChanged,
          );
        }
      }
    }

    final observation = state.observation;
    if (observation != null && observation.proxyRunning) {
      for (final trace in observation.traces.values.where(
        (trace) => trace.ok,
      )) {
        _record(
          trace.target == AiTraceTarget.claude
              ? _Signal.claude
              : _Signal.chatgpt,
          trace.ip!,
          '${trace.target.label} · ${s.macEnvExitIpChanged}',
          level: BannerLevel.warning,
        );
      }
    }
    final path = state.dnsPath;
    if (path != null) {
      final routes =
          path.routes.entries.map((e) => '${e.key}/${e.value}').toList()
            ..sort();
      _record(
        _Signal.dns,
        (path.verified, routes.join(',')),
        path.verified ? s.macEnvDnsChanged : s.macEnvDnsUnverified,
        level: path.verified ? BannerLevel.info : BannerLevel.warning,
      );
    }
    final proxies = state.proxies;
    if (proxies.available) {
      final conflict = proxies.conflicts.isNotEmpty;
      _record(
        _Signal.conflicts,
        conflict,
        conflict ? s.macEnvConflictReview : s.macEnvProxyClear,
        level: conflict ? BannerLevel.warning : BannerLevel.info,
      );
    }
    final snapshot = state.snapshot;
    if (snapshot?.currentLanguage != null &&
        snapshot?.currentTimezone != null) {
      _record(_Signal.system, (
        snapshot!.currentLanguage,
        snapshot.currentTimezone,
      ), s.macEnvSystemChanged);
    }
    final browser = state.browserCheck;
    if (browser != null) {
      _record(_Signal.browser, (
        browser.acceptLanguage,
        browser.languages.join(','),
        browser.timezone,
      ), s.macEnvBrowserChanged);
    }

    final sample = state.routeSample;
    if (sample == null || !sample.sampled || sample.error != null) return;
    if (sample.hasDirectLeak ||
        sample.proxyCount > 0 && sample.unknownCount == 0) {
      _record(
        _Signal.direct,
        sample.hasDirectLeak,
        sample.hasDirectLeak ? s.macEnvDirectDetected : s.macEnvNoDirectSample,
        level: sample.hasDirectLeak ? BannerLevel.error : BannerLevel.info,
        warnOnFirst: sample.hasDirectLeak,
      );
    }
  }

  GuardAlert? take() {
    if (_pending.isEmpty) return null;
    const priority = [BannerLevel.error, BannerLevel.warning, BannerLevel.info];
    final alerts = [
      for (final level in priority)
        ..._pending.values.where((item) => item.level == level),
    ];
    _pending.clear();
    return (
      level: alerts.first.level,
      text: alerts.map((e) => e.text).join(' · '),
    );
  }
}

final aiGuardAlertsProvider = Provider<void>((ref) {
  if (ref.watch(safeModeProvider)) return;
  final monitor = GuardAlertMonitor();
  Timer? timer;
  void flush() {
    timer = null;
    final alert = monitor.take();
    if (alert == null) return;
    final title = currentAppLocalizations.macEnvTitle;
    dialogs.showBanner(alert.text, level: alert.level);
    if (ref.read(macEnvironmentProvider).prefs.backgroundAlerts) {
      unawaited(
        ref
            .read(guardNotificationsProvider)
            .post('$appDisplayName · $title', alert.text),
      );
    }
  }

  void update() {
    final network = ref.read(guardNetworkChecksProvider);
    monitor.update(
      running: ref.read(runTimeProvider) != null,
      network: network,
      state: ref.read(macEnvironmentProvider),
      chain: network.aiChain ? ref.read(aiChainProvider) : null,
      activeIndex: network.aiChain
          ? ref.read(aiChainActiveIndexProvider)
          : null,
      profileId: ref.read(currentProfileProvider)?.id,
    );
    if (monitor.hasChanges) {
      timer ??= Timer(const Duration(milliseconds: 650), flush);
    }
  }

  ref.listen(macEnvironmentProvider, (_, _) => update());
  ref.listen(guardNetworkChecksProvider, (_, _) => update());
  ref.listen(aiChainActiveIndexProvider, (_, _) => update());
  ref.listen(
    runTimeProvider.select((time) => time != null),
    (_, _) => update(),
  );
  ref.onDispose(() => timer?.cancel());
  update();
});
