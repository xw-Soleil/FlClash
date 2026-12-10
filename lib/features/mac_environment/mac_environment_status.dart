import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/models/models.dart';

enum AiGuardTone { protected, attention, leak, idle }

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
}

enum GuardCheckStatus { ok, warning, error, unknown }

enum GuardDnsOwner { tun, otherTun, system }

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
    required this.checks,
    required this.network,
    required this.dnsOwner,
    required this.chromeFollowsSystem,
  });

  final AiGuardTone tone;
  final List<GuardCheck> checks;
  final GuardNetworkChecks network;
  final GuardDnsOwner dnsOwner;
  final bool chromeFollowsSystem;

  GuardCheck operator [](GuardCheckId id) =>
      checks.firstWhere((check) => check.id == id);

  int get issues => checks
      .where(
        (check) =>
            check.status == GuardCheckStatus.warning ||
            check.status == GuardCheckStatus.error,
      )
      .length;
}

String formatProfileLocation(EnvironmentProfile profile) =>
    profile.city != null && profile.city!.isNotEmpty
    ? '${profile.countryCode} (${profile.city})'
    : profile.countryCode;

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

/// Clash-family cores hand their TUN and its resolver an address from the
/// benchmarking block, so a system resolver there is some proxy's TUN.
bool _isTunResolver(String address) {
  final parts = address.split('.');
  return parts.length == 4 &&
      parts[0] == '198' &&
      (parts[1] == '18' || parts[1] == '19');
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

/// What the system should match is the exit the proxy shows now, or failing
/// that the environment last applied. [running] is this app's own proxy: its
/// TUN, IPv6 and competing proxies only matter while it carries the traffic.
AiGuardStatus resolveAiGuardStatus({
  required MacEnvironmentState state,
  required IpInfo? exit,
  required GuardNetworkChecks network,
  required bool running,
}) {
  final snapshot = state.snapshot;
  final values = snapshot?.values ?? const <String, Object?>{};
  final detected = state.detectedExitProfile;
  final observation = state.observation;
  final drift = observation?.hasIpDrift ?? false;
  final exitValue = detected?.exitIp != null
      ? '${detected!.countryCode} · ${detected.exitIp}'
      : exit == null
      ? null
      : '${exit.countryCode} · ${exit.ip}';
  final language = detected?.language ?? snapshot?.targetLanguage;
  final forcedChrome = (values['chromePolicy'] as List?)?.firstOrNull
      ?.toString();
  final ownChrome = forcedChrome ?? _ownChromeLanguage(state, language);
  final wrongCountry =
      detected == null &&
      snapshot?.exitCheck(exit?.countryCode).matches == false;
  final dnsOwner = running && network.tun
      ? GuardDnsOwner.tun
      : (state.dns ?? const []).any(_isTunResolver)
      ? GuardDnsOwner.otherTun
      : GuardDnsOwner.system;
  final conflicts = state.conflictProxyApps;
  GuardCheckStatus whileRunning(bool ok) => !running
      ? GuardCheckStatus.unknown
      : ok
      ? GuardCheckStatus.ok
      : GuardCheckStatus.warning;
  final sample = observation?.routeSample;
  final checks = [
    GuardCheck(
      GuardCheckId.exit,
      exitValue == null
          ? GuardCheckStatus.unknown
          : drift || wrongCountry
          ? GuardCheckStatus.warning
          : GuardCheckStatus.ok,
      actual: exitValue,
      expected: wrongCountry ? snapshot?.targetCountryCode : null,
    ),
    _compare(
      GuardCheckId.timezone,
      detected?.timezone ?? snapshot?.targetTimezone,
      snapshot?.currentTimezone,
    ),
    _compare(GuardCheckId.language, language, snapshot?.currentLanguage),
    _compare(
      GuardCheckId.chrome,
      language,
      ownChrome ?? snapshot?.currentLanguage,
    ),
    GuardCheck(GuardCheckId.tun, whileRunning(network.tun)),
    GuardCheck(GuardCheckId.ipv6, whileRunning(network.ipv6Off)),
    GuardCheck(
      GuardCheckId.dns,
      dnsOwner != GuardDnsOwner.system
          ? GuardCheckStatus.ok
          : running
          ? GuardCheckStatus.warning
          : GuardCheckStatus.unknown,
      actual: dnsOwner == GuardDnsOwner.tun ? null : state.dns?.join(', '),
    ),
    GuardCheck(
      GuardCheckId.conflicts,
      conflicts.isEmpty ? GuardCheckStatus.ok : whileRunning(false),
      actual: conflicts.isEmpty ? null : conflicts.join(', '),
    ),
    GuardCheck(
      GuardCheckId.routes,
      sample == null || !sample.sampled
          ? GuardCheckStatus.unknown
          : sample.hasDirectLeak
          ? GuardCheckStatus.error
          : GuardCheckStatus.ok,
    ),
  ];

  final timezone = checks[1];
  final unmatched = checks
      .sublist(1, 4)
      .any((check) => check.status == GuardCheckStatus.warning);
  final traceFailed =
      running &&
      (observation?.traces.values.any((trace) => !trace.ok) ?? false);
  final unprotected = state.prefs.enabled && running && !network.ok;
  final tone = sample?.hasDirectLeak ?? false
      ? AiGuardTone.leak
      : state.error != null ||
            drift ||
            (running && conflicts.isNotEmpty) ||
            unmatched ||
            wrongCountry ||
            traceFailed ||
            unprotected
      ? AiGuardTone.attention
      : timezone.status == GuardCheckStatus.ok ||
            snapshot?.targetTimezone != null
      ? AiGuardTone.protected
      : AiGuardTone.idle;
  return AiGuardStatus(
    tone: tone,
    checks: checks,
    network: network,
    dnsOwner: dnsOwner,
    chromeFollowsSystem: ownChrome == null,
  );
}
