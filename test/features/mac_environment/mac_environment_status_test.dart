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
  bool running = true,
}) => resolveAiGuardStatus(
  state: state,
  exit: exit,
  network: network,
  running: running,
);

void main() {
  test('nothing applied and no exit detected is idle', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(timezone: 'Asia/Shanghai', chromePolicy: null),
      ),
      exit: null,
      running: false,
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
    expect(status[GuardCheckId.chrome].actual, 'zh-Hans-CN');
    expect(status.chromeFollowsSystem, isTrue);
    expect(status.issues, 3);
  });

  test('Chrome with no language of its own follows the system', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(chromePolicy: null),
        detectedExitProfile: _newYork,
      ),
      running: false,
    );

    expect(status[GuardCheckId.chrome].status, GuardCheckStatus.ok);
    expect(status[GuardCheckId.chrome].actual, 'en-US');
    expect(status.chromeFollowsSystem, isTrue);
    expect(status.tone, AiGuardTone.protected);
  });

  test('a Chrome profile that sets its own language is judged by it', () {
    MacEnvironmentState state({
      ChromeLanguageMode mode = ChromeLanguageMode.policy,
      String? picked,
      Object? policy,
    }) => MacEnvironmentState(
      snapshot: _system(chromePolicy: policy),
      detectedExitProfile: _newYork,
      profile: picked,
      chromeLanguages: const {'Default': 'en-US', 'Work': 'zh-CN'},
      prefs: EnvironmentGuardPrefs(chromeLanguageMode: mode),
    );

    final any = _resolve(state());
    expect(any[GuardCheckId.chrome].actual, 'zh-CN');
    expect(any[GuardCheckId.chrome].expected, 'en-US');
    expect(any.chromeFollowsSystem, isFalse);
    expect(any.tone, AiGuardTone.attention);

    final picked = _resolve(
      state(mode: ChromeLanguageMode.profile, picked: 'Default'),
    );
    expect(picked[GuardCheckId.chrome].status, GuardCheckStatus.ok);

    final other = _resolve(
      state(mode: ChromeLanguageMode.profile, picked: 'Work'),
    );
    expect(other[GuardCheckId.chrome].expected, 'en-US');

    final forced = _resolve(state(policy: const ['en-US', 'en']));
    expect(forced[GuardCheckId.chrome].status, GuardCheckStatus.ok);
    expect(forced[GuardCheckId.chrome].actual, 'en-US');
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
      running: false,
    );

    expect(status.tone, AiGuardTone.attention);
    expect(status[GuardCheckId.exit].status, GuardCheckStatus.warning);
    expect(status[GuardCheckId.exit].expected, 'GB');
    expect(status[GuardCheckId.timezone].status, GuardCheckStatus.ok);
  });

  test('this app\'s TUN and IPv6 only count while its proxy runs', () {
    const open = GuardNetworkChecks(tun: false, ipv6Off: false);
    MacEnvironmentState state(bool enabled) => MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
      observation: _observed(),
      dns: const ['192.168.1.1'],
      prefs: EnvironmentGuardPrefs(enabled: enabled),
    );

    final stopped = _resolve(state(true), network: open, running: false);
    expect(stopped.tone, AiGuardTone.protected);
    expect(stopped[GuardCheckId.tun].status, GuardCheckStatus.unknown);
    expect(stopped[GuardCheckId.ipv6].status, GuardCheckStatus.unknown);
    expect(stopped[GuardCheckId.dns].status, GuardCheckStatus.unknown);
    expect(stopped.network.tun, isFalse);
    expect(stopped.issues, 0);

    final off = _resolve(state(false), network: open);
    expect(off.tone, AiGuardTone.protected);
    expect(off[GuardCheckId.tun].status, GuardCheckStatus.warning);
    expect(off[GuardCheckId.ipv6].status, GuardCheckStatus.warning);
    expect(off[GuardCheckId.dns].actual, '192.168.1.1');
    expect(off.dnsOwner, GuardDnsOwner.system);
    expect(off.issues, 3);

    expect(_resolve(state(true), network: open).tone, AiGuardTone.attention);
    final own = _resolve(state(true));
    expect(own.dnsOwner, GuardDnsOwner.tun);
    expect(own[GuardCheckId.dns].actual, isNull);
  });

  test('the system proxy carrying the traffic is protection enough; with '
      'neither it nor TUN the guard says so', () {
    final state = MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
      observation: _observed(),
      dns: const ['192.168.1.1'],
      prefs: const EnvironmentGuardPrefs(enabled: true),
    );
    const viaSystemProxy = GuardNetworkChecks(
      tun: false,
      ipv6Off: true,
      systemProxy: true,
    );
    expect((viaSystemProxy.captured, viaSystemProxy.ok), (true, true));
    final carried = _resolve(state, network: viaSystemProxy);
    expect(carried.tone, AiGuardTone.protected);
    expect(carried[GuardCheckId.tun].status, GuardCheckStatus.unknown);
    expect(carried[GuardCheckId.dns].status, GuardCheckStatus.unknown);
    expect(carried.issues, 0);

    const neither = GuardNetworkChecks(tun: false, ipv6Off: true);
    expect((neither.captured, neither.ok), (false, false));
    final bypassed = _resolve(state, network: neither);
    expect(bypassed.tone, AiGuardTone.attention);
    expect(bypassed[GuardCheckId.tun].status, GuardCheckStatus.warning);
    expect(bypassed[GuardCheckId.dns].status, GuardCheckStatus.warning);

    const both = GuardNetworkChecks(
      tun: true,
      ipv6Off: true,
      systemProxy: true,
    );
    expect(
      _resolve(state, network: both)[GuardCheckId.tun].status,
      GuardCheckStatus.ok,
    );
  });

  test('a resolver in the TUN block belongs to some proxy\'s TUN', () {
    const noTun = GuardNetworkChecks(tun: false, ipv6Off: true);
    MacEnvironmentState state(String resolver) => MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
      dns: [resolver],
    );

    for (final running in [false, true]) {
      final status = _resolve(
        state('198.18.0.2'),
        network: noTun,
        running: running,
      );
      expect(status.dnsOwner, GuardDnsOwner.otherTun);
      expect(status[GuardCheckId.dns].status, GuardCheckStatus.ok);
      expect(status[GuardCheckId.dns].actual, '198.18.0.2');
    }
    expect(
      _resolve(state('198.19.255.1'), network: noTun).dnsOwner,
      GuardDnsOwner.otherTun,
    );
    for (final resolver in ['198.180.0.2', '198.20.0.2', '8.8.8.8', '::1']) {
      final status = _resolve(state(resolver), network: noTun);
      expect(status.dnsOwner, GuardDnsOwner.system);
      expect(status[GuardCheckId.dns].status, GuardCheckStatus.warning);
    }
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

    final crowded = base.copyWith(
      conflictProxyApps: const ['Clash Verge', 'Surge'],
    );
    final conflict = _resolve(crowded);
    expect(conflict.tone, AiGuardTone.attention);
    expect(conflict[GuardCheckId.conflicts].status, GuardCheckStatus.warning);
    expect(conflict[GuardCheckId.conflicts].actual, 'Clash Verge, Surge');

    final elsewhere = _resolve(crowded, running: false);
    expect(elsewhere.tone, AiGuardTone.protected);
    expect(elsewhere[GuardCheckId.conflicts].status, GuardCheckStatus.unknown);
    expect(elsewhere[GuardCheckId.conflicts].actual, 'Clash Verge, Surge');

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
