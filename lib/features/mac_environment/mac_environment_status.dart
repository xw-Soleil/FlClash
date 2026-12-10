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

class GuardCheck {
  const GuardCheck(this.id, this.status, {this.actual, this.expected});

  final GuardCheckId id;
  final GuardCheckStatus status;
  final String? actual;

  /// Set only while [actual] differs from it.
  final String? expected;
}

class AiGuardStatus {
  const AiGuardStatus({required this.tone, required this.checks});

  final AiGuardTone tone;
  final List<GuardCheck> checks;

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

/// What the system should match is the exit the proxy shows now, or failing
/// that the environment last applied.
AiGuardStatus resolveAiGuardStatus({
  required MacEnvironmentState state,
  required IpInfo? exit,
  required GuardNetworkChecks network,
}) {
  final snapshot = state.snapshot;
  final values = snapshot?.values ?? const <String, Object?>{};
  final detected = state.detectedExitProfile;
  final observation = state.observation;
  final running = observation?.proxyRunning ?? false;
  final drift = observation?.hasIpDrift ?? false;
  final exitValue = detected?.exitIp != null
      ? '${detected!.countryCode} · ${detected.exitIp}'
      : exit == null
      ? null
      : '${exit.countryCode} · ${exit.ip}';
  final language = detected?.language ?? snapshot?.targetLanguage;
  final policy = state.prefs.chromeLanguageMode == ChromeLanguageMode.policy;
  final chromeValue = policy
      ? values['chromePolicy']
      : (values['chrome:${state.profile}'] as String?)?.split(',');
  final wrongCountry =
      detected == null &&
      snapshot?.exitCheck(exit?.countryCode).matches == false;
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
      policy || state.profile != null ? language : null,
      (chromeValue as List?)?.firstOrNull?.toString(),
    ),
    GuardCheck(
      GuardCheckId.tun,
      network.tun ? GuardCheckStatus.ok : GuardCheckStatus.warning,
    ),
    GuardCheck(
      GuardCheckId.ipv6,
      network.ipv6Off ? GuardCheckStatus.ok : GuardCheckStatus.warning,
    ),
    GuardCheck(
      GuardCheckId.dns,
      network.tun ? GuardCheckStatus.ok : GuardCheckStatus.warning,
      actual: network.tun ? null : state.dns?.join(', '),
    ),
    GuardCheck(
      GuardCheckId.conflicts,
      state.conflictProxyApps.isEmpty
          ? GuardCheckStatus.ok
          : GuardCheckStatus.warning,
      actual: state.conflictProxyApps.isEmpty
          ? null
          : state.conflictProxyApps.join(', '),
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
      running && observation!.traces.values.any((trace) => !trace.ok);
  final unprotected = state.prefs.enabled && running && !network.ok;
  final tone = sample?.hasDirectLeak ?? false
      ? AiGuardTone.leak
      : state.error != null ||
            drift ||
            state.conflictProxyApps.isNotEmpty ||
            unmatched ||
            wrongCountry ||
            traceFailed ||
            unprotected
      ? AiGuardTone.attention
      : timezone.status == GuardCheckStatus.ok ||
            snapshot?.targetTimezone != null
      ? AiGuardTone.protected
      : AiGuardTone.idle;
  return AiGuardStatus(tone: tone, checks: checks);
}
