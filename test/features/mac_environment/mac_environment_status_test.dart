import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

const _newYork = EnvironmentProfile(
  countryCode: 'US',
  timezone: 'America/New_York',
  language: 'en-US',
  city: 'New York',
  regionCode: 'US',
  exitIp: '198.51.100.42',
);
const _safe = GuardNetworkChecks(tun: true, ipv6Off: true);
const _exit = IpInfo(ip: '198.51.100.42', countryCode: 'US');

EnvironmentSnapshot _system({
  String timezone = 'America/New_York',
  String language = 'en-US',
  Object? chromePolicy = const ['en-US', 'en'],
  Map<String, Object?> extra = const {},
  EnvironmentJournal? journal,
}) => EnvironmentSnapshot(journal ?? EnvironmentJournal(), {
  'timezone': timezone,
  'autoTimezone': false,
  'languages': [language],
  'locale': 'en_US',
  'chromePolicy': chromePolicy,
  ...extra,
}, {});

AiExitObservation _observed({
  int direct = 0,
  ExitIpChange change = ExitIpChange.same,
}) => AiExitObservation(
  checkedAt: DateTime(2026, 12, 9),
  proxyRunning: true,
  mixedPort: 7890,
  traces: {
    AiTraceTarget.claude: AiExitTraceResult(
      target: AiTraceTarget.claude,
      stage: AiTraceStage.ok,
      ip: '198.51.100.42',
      ipChange: change,
    ),
  },
  routeSample: AiRouteSample(sampled: true, proxyCount: 3, directCount: direct),
);

AiGuardStatus _resolve(
  MacEnvironmentState state, {
  IpInfo? exit = _exit,
  GuardNetworkChecks network = _safe,
}) => resolveAiGuardStatus(state: state, exit: exit, network: network);

void main() {
  test('nothing applied and no exit detected is idle', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(timezone: 'Asia/Shanghai', chromePolicy: null),
      ),
      exit: null,
    );

    expect(status.tone, AiGuardTone.idle);
    expect(status[GuardCheckId.exit].status, GuardCheckStatus.unknown);
    expect(status[GuardCheckId.timezone].status, GuardCheckStatus.unknown);
    expect(status[GuardCheckId.timezone].actual, 'Asia/Shanghai');
    expect(status[GuardCheckId.routes].status, GuardCheckStatus.unknown);
  });

  test('a system that follows the detected exit is protected', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(),
        detectedExitProfile: _newYork,
        observation: _observed(),
        prefs: const EnvironmentGuardPrefs(enabled: true),
      ),
    );

    expect(status.tone, AiGuardTone.protected);
    expect(status.issues, 0);
    expect(status[GuardCheckId.exit].actual, 'US · 198.51.100.42');
    expect(
      status.checks.every((check) => check.status == GuardCheckStatus.ok),
      isTrue,
    );
  });

  test('each setting off the exit names what it should be', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(
          timezone: 'Asia/Shanghai',
          language: 'zh-Hans-CN',
          chromePolicy: null,
        ),
        detectedExitProfile: _newYork,
        observation: _observed(),
      ),
    );

    expect(status.tone, AiGuardTone.attention);
    expect(status[GuardCheckId.timezone].expected, 'America/New_York');
    expect(status[GuardCheckId.language].expected, 'en-US');
    expect(status[GuardCheckId.chrome].expected, 'en-US');
    expect(status[GuardCheckId.chrome].actual, isNull);
    expect(status.issues, 3);
  });

  test('the Chrome language is judged by the method in use', () {
    const profileMode = EnvironmentGuardPrefs(
      chromeLanguageMode: ChromeLanguageMode.profile,
    );
    final unpicked = _resolve(
      MacEnvironmentState(
        snapshot: _system(chromePolicy: null),
        detectedExitProfile: _newYork,
        prefs: profileMode,
      ),
    );
    expect(unpicked[GuardCheckId.chrome].status, GuardCheckStatus.unknown);
    expect(unpicked.tone, AiGuardTone.protected);

    final picked = _resolve(
      MacEnvironmentState(
        snapshot: _system(
          chromePolicy: null,
          extra: const {'chrome:Default': 'en-US,en'},
        ),
        detectedExitProfile: _newYork,
        profile: 'Default',
        prefs: profileMode,
      ),
    );
    expect(picked[GuardCheckId.chrome].status, GuardCheckStatus.ok);

    final stale = _resolve(
      MacEnvironmentState(
        snapshot: _system(
          chromePolicy: null,
          extra: const {'chrome:Default': 'zh-CN,zh'},
        ),
        detectedExitProfile: _newYork,
        profile: 'Default',
        prefs: profileMode,
      ),
    );
    expect(stale[GuardCheckId.chrome].expected, 'en-US');
    expect(stale.tone, AiGuardTone.attention);
  });

  test('an exit outside the applied region is flagged before it is '
      'located', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(
          timezone: 'Europe/London',
          language: 'en-GB',
          chromePolicy: const ['en-GB', 'en'],
          journal: EnvironmentJournal(region: 'UK'),
        ),
      ),
      exit: const IpInfo(ip: '192.0.2.1', countryCode: 'JP'),
    );

    expect(status.tone, AiGuardTone.attention);
    expect(status[GuardCheckId.exit].status, GuardCheckStatus.warning);
    expect(status[GuardCheckId.exit].expected, 'GB');
    expect(status[GuardCheckId.timezone].status, GuardCheckStatus.ok);
  });

  test('an unprotected network only counts while the guard runs', () {
    const open = GuardNetworkChecks(tun: false, ipv6Off: false);
    MacEnvironmentState state(bool enabled) => MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
      observation: _observed(),
      dns: const ['192.168.1.1'],
      prefs: EnvironmentGuardPrefs(enabled: enabled),
    );

    final off = _resolve(state(false), network: open);
    expect(off.tone, AiGuardTone.protected);
    expect(off[GuardCheckId.tun].status, GuardCheckStatus.warning);
    expect(off[GuardCheckId.ipv6].status, GuardCheckStatus.warning);
    expect(off[GuardCheckId.dns].actual, '192.168.1.1');
    expect(off.issues, 3);

    expect(_resolve(state(true), network: open).tone, AiGuardTone.attention);
    expect(_resolve(state(true))[GuardCheckId.dns].actual, isNull);
  });

  test('a drifting exit, a competing proxy and an error ask for attention', () {
    final base = MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
      observation: _observed(),
    );

    final drift = _resolve(
      base.copyWith(observation: _observed(change: ExitIpChange.changed)),
    );
    expect(drift.tone, AiGuardTone.attention);
    expect(drift[GuardCheckId.exit].status, GuardCheckStatus.warning);

    final conflict = _resolve(
      base.copyWith(conflictProxyApps: const ['Clash Verge', 'Surge']),
    );
    expect(conflict.tone, AiGuardTone.attention);
    expect(conflict[GuardCheckId.conflicts].actual, 'Clash Verge, Surge');

    expect(
      _resolve(base.activity(error: 'Read failed')).tone,
      AiGuardTone.attention,
    );
  });

  test('a direct AI connection outranks every other finding', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(timezone: 'Asia/Shanghai'),
        detectedExitProfile: _newYork,
        observation: _observed(direct: 1),
        conflictProxyApps: const ['Surge'],
      ),
    );

    expect(status.tone, AiGuardTone.leak);
    expect(status[GuardCheckId.routes].status, GuardCheckStatus.error);
  });

  test('the location names the city when the exit has one', () {
    expect(formatProfileLocation(_newYork), 'US (New York)');
    expect(
      formatProfileLocation(
        const EnvironmentProfile(
          countryCode: 'JP',
          timezone: 'Asia/Tokyo',
          language: 'ja-JP',
        ),
      ),
      'JP',
    );
  });
}
