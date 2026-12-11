import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/l10n/l10n.dart';

enum EnvironmentRegion {
  us('US', 'US', 'America/Los_Angeles', 'en-US'),
  jp('JP', 'JP', 'Asia/Tokyo', 'ja-JP'),
  hk('HK', 'HK', 'Asia/Hong_Kong', 'zh-HK'),
  tw('TW', 'TW', 'Asia/Taipei', 'zh-TW'),
  sg('SG', 'SG', 'Asia/Singapore', 'en-SG'),
  uk('UK', 'GB', 'Europe/London', 'en-GB'),
  de('DE', 'DE', 'Europe/Berlin', 'de-DE');

  const EnvironmentRegion(
    this.code,
    this.countryCode,
    this.timezone,
    this.language,
  );

  final String code;
  final String countryCode;
  final String timezone;
  final String language;
  String get locale => language.replaceAll('-', '_');

  String label(AppLocalizations strings) => switch (this) {
    us => strings.macEnvUnitedStates,
    jp => strings.macEnvJapan,
    hk => strings.macEnvHongKong,
    tw => strings.macEnvTaiwan,
    sg => strings.macEnvSingapore,
    uk => strings.macEnvUnitedKingdom,
    de => strings.macEnvGermany,
  };
}

String formatProfileLocation(EnvironmentProfile profile) =>
    profile.city != null && profile.city!.isNotEmpty
    ? '${profile.countryCode} (${profile.city})'
    : profile.countryCode;

final _timezonePattern = RegExp(r'^([A-Za-z0-9_+-]+/)*[A-Za-z0-9_+-]+$');

bool validTimezone(String timezone) => _timezonePattern.hasMatch(timezone);

class EnvironmentProfile {
  const EnvironmentProfile({
    required this.countryCode,
    required this.timezone,
    required this.language,
    this.city,
    this.regionCode,
    this.exitIp,
    this.source,
  });

  final String countryCode;
  final String timezone;
  final String language;
  final String? city;
  final String? regionCode;
  final String? exitIp;
  final String? source;
  String get locale => language.replaceAll('-', '_');

  factory EnvironmentProfile.fromRegion(EnvironmentRegion region) =>
      EnvironmentProfile(
        countryCode: region.countryCode,
        timezone: region.timezone,
        language: region.language,
        regionCode: region.code,
        source: 'Preset',
      );

  static final _countries = <String, (String, String)>{
    for (final region in EnvironmentRegion.values)
      region.countryCode: (region.timezone, region.language),
    'KR': ('Asia/Seoul', 'ko-KR'),
    'FR': ('Europe/Paris', 'fr-FR'),
    'CA': ('America/Toronto', 'en-CA'),
    'AU': ('Australia/Sydney', 'en-AU'),
    'NL': ('Europe/Amsterdam', 'nl-NL'),
    'CH': ('Europe/Zurich', 'de-CH'),
    'SE': ('Europe/Stockholm', 'sv-SE'),
    'NO': ('Europe/Oslo', 'nb-NO'),
    'FI': ('Europe/Helsinki', 'fi-FI'),
    'DK': ('Europe/Copenhagen', 'da-DK'),
    'IE': ('Europe/Dublin', 'en-IE'),
    'IT': ('Europe/Rome', 'it-IT'),
    'ES': ('Europe/Madrid', 'es-ES'),
    'PT': ('Europe/Lisbon', 'pt-PT'),
    'AT': ('Europe/Vienna', 'de-AT'),
    'BE': ('Europe/Brussels', 'nl-BE'),
    'PL': ('Europe/Warsaw', 'pl-PL'),
    'CZ': ('Europe/Prague', 'cs-CZ'),
    'BR': ('America/Sao_Paulo', 'pt-BR'),
    'MX': ('America/Mexico_City', 'es-MX'),
    'IN': ('Asia/Kolkata', 'en-IN'),
    'MY': ('Asia/Kuala_Lumpur', 'ms-MY'),
    'TH': ('Asia/Bangkok', 'th-TH'),
    'VN': ('Asia/Ho_Chi_Minh', 'vi-VN'),
    'PH': ('Asia/Manila', 'en-PH'),
    'ID': ('Asia/Jakarta', 'id-ID'),
    'NZ': ('Pacific/Auckland', 'en-NZ'),
    'AE': ('Asia/Dubai', 'ar-AE'),
    'TR': ('Europe/Istanbul', 'tr-TR'),
    'RU': ('Europe/Moscow', 'ru-RU'),
    'CN': ('Asia/Shanghai', 'zh-CN'),
  };

  static String _country(String code) {
    final country = code.trim().toUpperCase();
    return country == 'UK' ? 'GB' : country;
  }

  static String defaultTimezoneForCountry(String countryCode) =>
      _countries[_country(countryCode)]?.$1 ?? 'Etc/UTC';

  static EnvironmentProfile fromExitGeo({
    required String ip,
    required String countryCode,
    String? timezone,
    String? city,
    String? source,
  }) {
    final country = _country(countryCode);
    final defaults = _countries[country] ?? ('Etc/UTC', 'en-US');
    return EnvironmentProfile(
      countryCode: country,
      timezone: timezone != null && validTimezone(timezone)
          ? timezone
          : defaults.$1,
      language: defaults.$2,
      regionCode: EnvironmentRegion.values
          .where((r) => r.countryCode == country)
          .firstOrNull
          ?.code,
      city: city,
      exitIp: ip,
      source: source,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EnvironmentProfile &&
      other.countryCode == countryCode &&
      other.timezone == timezone &&
      other.language == language &&
      other.city == city &&
      other.regionCode == regionCode &&
      other.exitIp == exitIp &&
      other.source == source;

  @override
  int get hashCode => Object.hash(
    countryCode,
    timezone,
    language,
    city,
    regionCode,
    exitIp,
    source,
  );
}

List<String> parseDnsIpList(String input) {
  final entries = input
      .split(RegExp(r'[\s,，]+'))
      .where((word) => word.isNotEmpty)
      .toList();
  if (entries.length > 12 ||
      entries.any((ip) => InternetAddress.tryParse(ip) == null)) {
    throw MessageException(currentAppLocalizations.macEnvDnsHint);
  }
  return entries.toSet().toList();
}

class EnvironmentJournal {
  EnvironmentJournal({
    Map<String, Object?> original = const {},
    Map<String, Object?> target = const {},
    this.region,
    this.countryCode,
  }) : original = _freeze(original),
       target = _freeze(target);

  static Map<String, Object?> _freeze(Map<String, Object?> values) =>
      Map.unmodifiable({
        for (final e in values.entries)
          e.key: switch (e.value) {
            final List list => List<String>.unmodifiable(list.cast<String>()),
            null || String() || bool() => e.value,
            _ => throw MessageException(
              currentAppLocalizations.macEnvInvalid(e.key),
            ),
          },
      });

  factory EnvironmentJournal.fromJson(Map<String, dynamic> json) =>
      EnvironmentJournal(
        original: json['original'] as Map<String, dynamic>,
        target: json['target'] as Map<String, dynamic>,
        region: json['region'] as String?,
        countryCode: json['countryCode'] as String?,
      );
  final Map<String, Object?> original;
  final Map<String, Object?> target;
  final String? region;
  final String? countryCode;

  Map<String, Object?> toJson() => {
    'original': original,
    'target': target,
    'region': region,
    if (countryCode != null) 'countryCode': countryCode,
  };
}

class EnvironmentSnapshot {
  const EnvironmentSnapshot(this.journal, this.values, this.errors);

  final EnvironmentJournal journal;
  final Map<String, Object?> values;
  final Map<String, String> errors;

  EnvironmentRegion? get targetRegion => EnvironmentRegion.values
      .where((r) => r.code == journal.region)
      .firstOrNull;
  String? get currentTimezone => values['timezone'] as String?;
  String? get currentLanguage =>
      (values['languages'] as List?)?.firstOrNull?.toString();
  String? get targetTimezone =>
      journal.target['timezone'] as String? ?? targetRegion?.timezone;
  String? get targetLanguage =>
      (journal.target['languages'] as List?)?.firstOrNull?.toString() ??
      targetRegion?.language;
  String? get targetCountryCode =>
      journal.countryCode ?? targetRegion?.countryCode;

  bool matches(EnvironmentProfile profile) =>
      currentTimezone == profile.timezone &&
      currentLanguage == profile.language &&
      values['locale'] == profile.locale &&
      values['autoTimezone'] == false;

  ConsistencyCheckItem timezoneCheck(String? expectedTimezone) =>
      ConsistencyCheckItem(expected: expectedTimezone, actual: currentTimezone);
  ConsistencyCheckItem exitCheck(String? country) => ConsistencyCheckItem(
    expected: targetCountryCode,
    actual: country?.toUpperCase(),
  );
}

class ConsistencyCheckItem {
  const ConsistencyCheckItem({this.expected, this.actual});
  final String? expected;
  final String? actual;
  bool? get matches => expected == null || actual == null || actual!.isEmpty
      ? null
      : expected == actual;
}

class DnsProbeResult {
  const DnsProbeResult(this.server, this.answers, {this.error});
  final String server;
  final List<String> answers;
  final String? error;
}

class EnvironmentRecoveryStep {
  const EnvironmentRecoveryStep(this.label, {this.error});
  final String label;
  final String? error;
}

class EnvironmentRecoveryReport {
  const EnvironmentRecoveryReport(this.steps);
  final List<EnvironmentRecoveryStep> steps;
  bool get ok => steps.every((step) => step.error == null);
}

enum ChromeLanguageMode { policy, profile }

class EnvironmentGuardPrefs {
  const EnvironmentGuardPrefs({
    this.enabled = false,
    this.chromeLanguageMode = ChromeLanguageMode.policy,
    this.homeTimezone,
  });

  factory EnvironmentGuardPrefs.fromJson(Map<String, dynamic> json) =>
      EnvironmentGuardPrefs(
        enabled: json['enabled'] == true,
        chromeLanguageMode:
            ChromeLanguageMode.values
                .where((mode) => mode.name == json['chromeLanguageMode'])
                .firstOrNull ??
            ChromeLanguageMode.policy,
        homeTimezone: switch (json['homeTimezone']) {
          final String zone when validTimezone(zone) => zone,
          _ => null,
        },
      );

  final bool enabled;
  final ChromeLanguageMode chromeLanguageMode;

  /// Where a restore puts the time zone. Kept apart from the journal, which
  /// would take a zone another proxy app had set for the user's own.
  final String? homeTimezone;

  EnvironmentGuardPrefs copyWith({
    bool? enabled,
    ChromeLanguageMode? chromeLanguageMode,
    String? homeTimezone,
  }) => EnvironmentGuardPrefs(
    enabled: enabled ?? this.enabled,
    chromeLanguageMode: chromeLanguageMode ?? this.chromeLanguageMode,
    homeTimezone: homeTimezone ?? this.homeTimezone,
  );

  Map<String, Object?> toJson() => {
    'enabled': enabled,
    'chromeLanguageMode': chromeLanguageMode.name,
    'homeTimezone': ?homeTimezone,
  };
}

class GuardNetworkChecks {
  const GuardNetworkChecks({
    required this.tun,
    required this.ipv6Off,
    this.systemProxy = false,
    this.guarded = false,
    this.aiExit,
  });
  final bool tun;
  final bool ipv6Off;
  final bool systemProxy;

  /// The guard's rules are in force: the TUN, rule mode and the AI exit group.
  final bool guarded;

  /// The proxy picked in the AI exit group; null while it blocks AI traffic.
  final String? aiExit;

  /// Something hands the machine's traffic to the proxy. The system proxy
  /// counts, though an app is free to ignore it where TUN leaves no choice.
  bool get captured => tun || systemProxy;
  bool get ok => captured && ipv6Off;
}

enum AiTraceTarget {
  claude('Claude', 'claude.ai'),
  chatgpt('ChatGPT', 'chatgpt.com');

  const AiTraceTarget(this.label, this.host);
  final String label;
  final String host;
}

enum ExitIpChange { first, same, changed, unknown }

enum AiTraceStage {
  ok,
  inactive,
  proxyConnect,
  tls,
  http,
  invalidTrace,
  timeout,
  failed,
}

class AiExitTraceResult {
  const AiExitTraceResult({
    required this.target,
    required this.stage,
    this.ip,
    this.countryCode,
    this.colo,
    this.latencyMs = 0,
    this.httpStatus,
    this.ipChange = ExitIpChange.unknown,
    this.error,
  });
  final AiTraceTarget target;
  final AiTraceStage stage;
  final String? ip;
  final String? countryCode;
  final String? colo;
  final int latencyMs;
  final int? httpStatus;
  final ExitIpChange ipChange;
  final String? error;
  bool get ok => stage == AiTraceStage.ok && (ip?.isNotEmpty ?? false);
}

class AiDirectConnectionItem {
  const AiDirectConnectionItem({
    required this.host,
    required this.process,
    required this.rule,
    required this.chain,
  });
  final String host;
  final String process;
  final String rule;
  final List<String> chain;
}

class AiRouteSample {
  const AiRouteSample({
    this.sampled = false,
    this.proxyCount = 0,
    this.directCount = 0,
    this.rejectedCount = 0,
    this.unknownCount = 0,
    this.directItems = const [],
    this.error,
  });
  final bool sampled;
  final int proxyCount;
  final int directCount;
  final int rejectedCount;
  final int unknownCount;
  final List<AiDirectConnectionItem> directItems;
  final String? error;
  int get total => proxyCount + directCount + rejectedCount + unknownCount;
  bool get hasDirectLeak => directCount > 0;
}

class AiExitObservation {
  const AiExitObservation({
    required this.checkedAt,
    required this.proxyRunning,
    required this.mixedPort,
    required this.traces,
    required this.routeSample,
  });
  final DateTime checkedAt;
  final bool proxyRunning;
  final int? mixedPort;
  final Map<AiTraceTarget, AiExitTraceResult> traces;
  final AiRouteSample routeSample;
  bool get hasIpDrift =>
      traces.values.any((trace) => trace.ipChange == ExitIpChange.changed);
  bool get hasDirectLeak => routeSample.hasDirectLeak;
}

enum DiagnosticCheckId { corePorts, aiPaths, dns, conflicts, systemEnv }

enum DiagnosticStatus { ok, warning, error, skipped }

class DiagnosticCheckItem {
  const DiagnosticCheckItem({
    required this.id,
    required this.status,
    required this.summary,
    this.detail,
    required this.durationMs,
  });
  final DiagnosticCheckId id;
  final DiagnosticStatus status;
  final String summary;
  final String? detail;
  final int durationMs;
}

class MacDiagnosticReport {
  const MacDiagnosticReport({
    required this.startedAt,
    required this.durationMs,
    required this.checks,
    required this.conflictProcesses,
    required this.findings,
    required this.scrubbedText,
  });
  final DateTime startedAt;
  final int durationMs;
  final List<DiagnosticCheckItem> checks;
  final List<String> conflictProcesses;
  final List<String> findings;
  final String scrubbedText;
}

class RecoveryConfirmation {
  const RecoveryConfirmation({
    required this.confirmed,
    this.terminateAiApps = false,
  });
  final bool confirmed;
  final bool terminateAiApps;
}
