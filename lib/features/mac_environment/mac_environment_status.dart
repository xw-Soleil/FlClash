import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/l10n/l10n.dart';

enum AiGuardTone { protected, attention, leak, idle }

/// Whether there is an AI exit abroad to compare the system against.
enum GuardExitState { stopped, resolving, none, found }

enum GuardCheckId {
  exit,
  timezone,
  language,
  chrome,
  tun,
  ipv6,
  dns,
  conflicts,
  routes,
  aiExit,
}

enum GuardCheckStatus { ok, warning, error, unknown }

enum GuardDnsOwner { tun, preferredTun, otherTun, system, mixed, unknown }

class GuardCheck {
  const GuardCheck(this.id, this.status, {this.actual, this.expected});

  final GuardCheckId id;
  final GuardCheckStatus status;
  final String? actual;

  /// Set only while [actual] differs from it.
  final String? expected;
}

class AiGuardStatus {
  const AiGuardStatus({
    required this.tone,
    required this.exit,
    required this.enabled,
    required this.checks,
    required this.network,
    required this.dnsOwner,
    required this.chromeFollowsSystem,
    this.cutOff = false,
    this.chromePolicyConflict = false,
  });

  final AiGuardTone tone;
  final GuardExitState exit;
  final bool enabled;
  final List<GuardCheck> checks;
  final GuardNetworkChecks network;
  final GuardDnsOwner dnsOwner;
  final bool chromeFollowsSystem;
  final bool chromePolicyConflict;

  /// The Core died under the guard and Claude is kept closed.
  final bool cutOff;

  GuardCheck operator [](GuardCheckId id) =>
      checks.firstWhere((check) => check.id == id);

  int get issues => checks
      .where(
        (check) =>
            check.status == GuardCheckStatus.warning ||
            check.status == GuardCheckStatus.error,
      )
      .length;

  String headline(AppLocalizations strings) => switch (tone) {
    AiGuardTone.protected => strings.macEnvStatusProtected,
    AiGuardTone.attention => strings.macEnvStatusAttention,
    AiGuardTone.leak when cutOff => strings.macEnvStatusCutOff,
    AiGuardTone.leak => strings.macEnvStatusLeak,
    AiGuardTone.idle when !enabled => strings.macEnvStatusOff,
    AiGuardTone.idle => exitText(strings),
  };

  Iterable<GuardCheck> get reviewOrder sync* {
    for (final severity in const [
      GuardCheckStatus.error,
      GuardCheckStatus.warning,
      GuardCheckStatus.unknown,
      GuardCheckStatus.ok,
    ]) {
      yield* checks.where((check) => check.status == severity);
    }
  }

  String reviewHeadline(AppLocalizations strings) {
    if (tone != AiGuardTone.attention) return headline(strings);
    if (network.aiChain &&
        network.aiExit == null &&
        exit != GuardExitState.stopped) {
      return chainStatus(strings);
    }
    final first = reviewOrder.firstOrNull;
    if (network.aiExitPending &&
        exit != GuardExitState.stopped &&
        first?.status != GuardCheckStatus.error) {
      return strings.macEnvExitPending;
    }
    if (first == null || first.status == GuardCheckStatus.ok) {
      return strings.macEnvCheckProgress;
    }
    if (first.status == GuardCheckStatus.unknown) {
      return switch (first.id) {
        GuardCheckId.chrome => strings.macEnvBrowserUnverified,
        GuardCheckId.dns => strings.macEnvDnsUnverified,
        GuardCheckId.conflicts => strings.macEnvProxyUnverified,
        GuardCheckId.exit => exitText(strings),
        _ => strings.macEnvCheckProgress,
      };
    }
    return switch (first.id) {
      GuardCheckId.aiExit => strings.macEnvAiExitBlocked,
      GuardCheckId.exit => strings.macEnvIpDrift,
      GuardCheckId.timezone => strings.macEnvTimeReview,
      GuardCheckId.language => strings.macEnvLocaleReview,
      GuardCheckId.chrome =>
        chromePolicyConflict
            ? strings.macEnvPolicyReview
            : strings.macEnvBrowserReview,
      GuardCheckId.tun => '${strings.tun} · ${strings.disabled}',
      GuardCheckId.ipv6 => '${strings.core} IPv6 · ${strings.enabled}',
      GuardCheckId.dns => 'DNS · ${dnsLabel(strings)}',
      GuardCheckId.conflicts =>
        first.status == GuardCheckStatus.error && first.actual != null
            ? strings.macEnvProxyOwner(first.actual!)
            : strings.macEnvConflictReview,
      GuardCheckId.routes => strings.macEnvRouteReview,
    };
  }

  String chainStatus(AppLocalizations strings) {
    if (network.aiExitPending) return strings.macEnvExitPending;
    if (network.aiChainTunMissing) return strings.aiChainTunMissing;
    if (network.aiChainUnavailable) return strings.aiChainUnavailable;
    return strings.aiChainBlocked;
  }

  String dnsLabel(AppLocalizations strings) => switch (dnsOwner) {
    GuardDnsOwner.tun => strings.macEnvDnsByTun,
    GuardDnsOwner.preferredTun => strings.macEnvDnsPriority,
    GuardDnsOwner.otherTun => strings.macEnvDnsByOtherTun,
    GuardDnsOwner.system => strings.macEnvDnsSystem,
    GuardDnsOwner.unknown => strings.macEnvDnsUnverified,
    GuardDnsOwner.mixed => strings.macEnvDnsMixed,
  };

  /// What stands in for the exit while there is none.
  String exitText(AppLocalizations strings) => switch (exit) {
    GuardExitState.stopped => strings.macEnvProxyInactive,
    GuardExitState.resolving => strings.macEnvResolvingExit,
    GuardExitState.none || GuardExitState.found => strings.macEnvNoAiExit,
  };
}

GuardCheck _compare(GuardCheckId id, String? expected, String? actual) {
  if (expected == null || actual == null) {
    return GuardCheck(
      id,
      expected == null ? GuardCheckStatus.unknown : GuardCheckStatus.warning,
      actual: actual,
      expected: expected,
    );
  }
  return expected == actual
      ? GuardCheck(id, GuardCheckStatus.ok, actual: actual)
      : GuardCheck(
          id,
          GuardCheckStatus.warning,
          actual: actual,
          expected: expected,
        );
}

GuardDnsOwner _dnsOwner(MacEnvironmentState state, bool running) {
  final path = state.dnsPath;
  if (path == null || path.uncertain || running && path.core == null) {
    return GuardDnsOwner.unknown;
  }
  if (running && path.verified) {
    return path.hasSecondary ? GuardDnsOwner.preferredTun : GuardDnsOwner.tun;
  }
  final devices = path.routes.values.toSet();
  if (devices.length > 1) return GuardDnsOwner.mixed;
  final device = devices.single!;
  if (!device.startsWith('utun')) return GuardDnsOwner.system;
  if (running && path.core?.device == device) {
    return GuardDnsOwner.unknown;
  }
  return GuardDnsOwner.otherTun;
}

/// The profiles that count are the picked one, or all of them when a policy
/// would cover them all. One that sets no language follows the system.
String? _ownChromeLanguage(MacEnvironmentState state, String? expected) {
  final picked = state.prefs.chromeLanguageMode == ChromeLanguageMode.profile
      ? state.profile
      : null;
  final own = [
    for (final entry in state.chromeLanguages.entries)
      if (picked == null || entry.key == picked) entry.value,
  ];
  return own.where((language) => language != expected).firstOrNull ??
      own.firstOrNull;
}

/// The system is compared with the AI exit abroad and with nothing else:
/// without one, direct traffic included, no row claims a difference.
/// [running] is this app's own proxy: its TUN, IPv6 and competing proxies
/// only matter while it carries the traffic.
AiGuardStatus resolveAiGuardStatus({
  required MacEnvironmentState state,
  required GuardNetworkChecks network,
  required bool running,
}) {
  final snapshot = state.snapshot;
  final values = snapshot?.values ?? const <String, Object?>{};
  final detected = state.detectedExitProfile;
  final observation = state.observation;
  final drift = observation?.hasIpDrift ?? false;
  final exit = !running
      ? GuardExitState.stopped
      : detected != null
      ? GuardExitState.found
      : observation == null || state.observing || state.resolvingExitGeo
      ? GuardExitState.resolving
      : GuardExitState.none;
  final language = detected?.language;
  final forcedChrome = (values['chromePolicy'] as List?)?.firstOrNull
      ?.toString();
  final ownChrome = forcedChrome ?? _ownChromeLanguage(state, language);
  final browser = state.browserCheck;
  final configured = ownChrome ?? snapshot?.currentLanguage;
  final observed = browser != null && browser.chrome;
  final policyConflict =
      snapshot?.chromeManaged == true && forcedChrome != language;
  final browserMatches =
      observed &&
      detected != null &&
      browser.matches(detected.language, detected.timezone);
  final chrome = policyConflict
      ? _compare(GuardCheckId.chrome, language, forcedChrome)
      : observed && detected != null
      ? GuardCheck(
          GuardCheckId.chrome,
          browserMatches ? GuardCheckStatus.ok : GuardCheckStatus.warning,
          actual: browser.languages.firstOrNull ?? browser.acceptLanguage,
          expected: browserMatches
              ? null
              : browser.timezone != detected.timezone
              ? detected.timezone
              : detected.language,
        )
      : configured == language
      ? GuardCheck(
          GuardCheckId.chrome,
          GuardCheckStatus.unknown,
          actual: configured,
        )
      : _compare(GuardCheckId.chrome, language, configured);
  final dnsOwner = _dnsOwner(state, running);
  final active = running ? state.dnsPath?.core : null;
  final proxies = state.proxies;
  final conflicts = proxies.conflicts;
  GuardCheckStatus whileRunning(bool? ok) => !running || ok == null
      ? GuardCheckStatus.unknown
      : ok
      ? GuardCheckStatus.ok
      : GuardCheckStatus.warning;
  final sample = state.routeSample;
  final checks = [
    GuardCheck(
      GuardCheckId.exit,
      detected == null
          ? GuardCheckStatus.unknown
          : drift
          ? GuardCheckStatus.warning
          : GuardCheckStatus.ok,
      actual: detected == null
          ? null
          : [detected.countryCode, ?detected.exitIp].join(' · '),
    ),
    if (detected != null &&
        snapshot?.currentTimezone == detected.timezone &&
        values['autoTimezone'] != false)
      GuardCheck(
        GuardCheckId.timezone,
        GuardCheckStatus.warning,
        actual: snapshot?.currentTimezone,
      )
    else
      _compare(
        GuardCheckId.timezone,
        detected?.timezone,
        snapshot?.currentTimezone,
      ),
    if (detected != null &&
        snapshot?.currentLanguage == language &&
        values['locale'] != detected.locale)
      GuardCheck(
        GuardCheckId.language,
        GuardCheckStatus.warning,
        actual: language,
        expected: detected.locale,
      )
    else
      _compare(GuardCheckId.language, language, snapshot?.currentLanguage),
    chrome,
    GuardCheck(GuardCheckId.tun, whileRunning(active?.tun)),
    if (network.guarded)
      GuardCheck(
        GuardCheckId.aiExit,
        !running || network.aiExitPending
            ? GuardCheckStatus.unknown
            : network.aiExit != null
            ? GuardCheckStatus.ok
            : GuardCheckStatus.error,
        actual: network.aiExit,
      ),
    GuardCheck(GuardCheckId.ipv6, whileRunning(active?.ipv6Off)),
    GuardCheck(
      GuardCheckId.dns,
      whileRunning(
        dnsOwner == GuardDnsOwner.unknown
            ? null
            : dnsOwner == GuardDnsOwner.tun ||
                  dnsOwner == GuardDnsOwner.preferredTun,
      ),
      actual: state.dnsPath?.detail,
    ),
    GuardCheck(
      GuardCheckId.conflicts,
      running && network.systemProxy && proxies.confirmed.isNotEmpty
          ? GuardCheckStatus.error
          : conflicts.isNotEmpty
          ? whileRunning(false)
          : proxies.available
          ? GuardCheckStatus.ok
          : GuardCheckStatus.unknown,
      actual: proxies.confirmed.isNotEmpty
          ? proxies.confirmed.join(', ')
          : conflicts.isEmpty
          ? null
          : conflicts.join(', '),
    ),
    GuardCheck(
      GuardCheckId.routes,
      sample == null || !sample.sampled || sample.total == 0
          ? GuardCheckStatus.unknown
          : sample.hasDirectLeak
          ? GuardCheckStatus.error
          : whileRunning(sample.unknownCount == 0 && sample.rejectedCount == 0),
    ),
  ];

  final unmatched = checks
      .sublist(1, 4)
      .any((check) => check.status == GuardCheckStatus.warning);
  final traceFailed =
      running &&
      (observation?.traces.values.any((trace) => !trace.ok) ?? false);
  final verified =
      running &&
      state.prefs.enabled &&
      network.guarded &&
      !state.observing &&
      !state.resolvingExitGeo &&
      observation?.proxyRunning == true &&
      AiTraceTarget.values.every(
        (target) => observation?.traces[target]?.ok == true,
      ) &&
      checks.every((check) => check.status == GuardCheckStatus.ok);
  final cutOff = state.cutOff != null;
  final tone = cutOff || (sample?.hasDirectLeak ?? false)
      ? AiGuardTone.leak
      : state.error != null ||
            drift ||
            (running && conflicts.isNotEmpty) ||
            unmatched ||
            traceFailed ||
            (running &&
                state.prefs.enabled &&
                (detected != null && !verified ||
                    network.guarded && network.aiExit == null))
      ? AiGuardTone.attention
      : verified
      ? AiGuardTone.protected
      : AiGuardTone.idle;
  return AiGuardStatus(
    tone: tone,
    exit: exit,
    enabled: state.prefs.enabled,
    checks: checks,
    network: network,
    dnsOwner: dnsOwner,
    chromeFollowsSystem:
        !observed && snapshot?.chromeManaged != true && ownChrome == null,
    cutOff: cutOff,
    chromePolicyConflict: policyConflict,
  );
}
