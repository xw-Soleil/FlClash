import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_status.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/l10n/l10n.dart';
import 'package:flutter/widgets.dart';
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
const _guarded = GuardNetworkChecks(
  tun: false,
  ipv6Off: false,
  guarded: true,
  aiExit: 'node',
);
const _core = (
  tun: true,
  ipv6Off: true,
  device: 'utun45',
  resolvers: ['198.18.0.2'],
);
const _path = MacDnsPath(core: _core, routes: {'198.18.0.2': 'utun45'});
const _browser = BrowserCheck(
  acceptLanguage: 'en-US',
  languages: ['en-US'],
  timezone: 'America/New_York',
  chrome: true,
);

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
    for (final target in AiTraceTarget.values)
      target: AiExitTraceResult(
        target: target,
        stage: AiTraceStage.ok,
        ip: '198.51.100.42',
        ipChange: change,
      ),
  },
  routeSample: AiRouteSample(sampled: true, proxyCount: 3, directCount: direct),
);

AiGuardStatus _resolve(
  MacEnvironmentState state, {
  GuardNetworkChecks network = _safe,
  bool running = true,
}) => resolveAiGuardStatus(state: state, network: network, running: running);

void main() {
  test('under the guard the AI exit has a row that blocks until a proxy is '
      'picked, and a Core lost under it reads red', () {
    const guarded = GuardNetworkChecks(tun: true, ipv6Off: true, guarded: true);
    final state = MacEnvironmentState(
      snapshot: _system(),
      prefs: const EnvironmentGuardPrefs(enabled: true),
    );
    expect(
      _resolve(state).checks.map((check) => check.id),
      isNot(contains(GuardCheckId.aiExit)),
    );
    var status = _resolve(state, network: guarded);
    expect(status[GuardCheckId.aiExit].status, GuardCheckStatus.error);
    expect(status.tone, AiGuardTone.attention);
    status = _resolve(
      state,
      network: const GuardNetworkChecks(
        tun: true,
        ipv6Off: true,
        guarded: true,
        aiExit: 'us-1',
      ),
    );
    expect(
      (status[GuardCheckId.aiExit].status, status[GuardCheckId.aiExit].actual),
      (GuardCheckStatus.ok, 'us-1'),
    );
    expect(
      _resolve(
        state,
        network: guarded,
        running: false,
      )[GuardCheckId.aiExit].status,
      GuardCheckStatus.unknown,
    );
    status = _resolve(
      state.copyWith(cutOff: const ['Claude']),
      network: guarded,
      running: false,
    );
    expect((status.tone, status.cutOff), (AiGuardTone.leak, true));
  });

  test('nothing applied and no exit detected is idle', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(timezone: 'Asia/Shanghai', chromePolicy: null),
      ),
      running: false,
    );

    expect(status.tone, AiGuardTone.idle);
    expect(status.exit, GuardExitState.stopped);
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
        dnsPath: _path,
        proxies: const MacProxyObservation(),
        browserCheck: _browser,
        prefs: const EnvironmentGuardPrefs(enabled: true),
      ),
      network: _guarded,
    );

    expect(status.tone, AiGuardTone.protected);
    expect(status.issues, 0);
    expect(status[GuardCheckId.exit].actual, 'US · 198.51.100.42');
    expect(
      status.checks.every((check) => check.status == GuardCheckStatus.ok),
      isTrue,
    );
  });

  test(
    'a managed language can still match when only the browser time zone differs',
    () {
      final strings = lookupAppLocalizations(const Locale('en'));
      final status = _resolve(
        MacEnvironmentState(
          snapshot: _system(extra: const {'chromeManaged': true}),
          detectedExitProfile: _newYork,
          browserCheck: const BrowserCheck(
            acceptLanguage: 'en-US',
            languages: ['en-US'],
            timezone: 'Europe/London',
            chrome: true,
          ),
        ),
      );
      expect(status.chromePolicyConflict, isFalse);
      expect(status.reviewHeadline(strings), strings.macEnvBrowserReview);
    },
  );

  test('browser results can contradict the stored preference', () {
    final base = MacEnvironmentState(
      snapshot: _system(),
      detectedExitProfile: _newYork,
    );
    for (final check in const [
      BrowserCheck(
        acceptLanguage: 'ja-JP',
        languages: ['en-US'],
        timezone: 'America/New_York',
        chrome: true,
      ),
      BrowserCheck(
        acceptLanguage: 'en-US',
        languages: ['ja-JP'],
        timezone: 'America/New_York',
        chrome: true,
      ),
      BrowserCheck(
        acceptLanguage: 'en-US',
        languages: ['en-US'],
        timezone: 'Asia/Tokyo',
        chrome: true,
      ),
    ]) {
      final status = _resolve(base.copyWith(browserCheck: check));
      expect(status[GuardCheckId.chrome].status, GuardCheckStatus.warning);
    }
    final other = _resolve(
      base.copyWith(
        browserCheck: const BrowserCheck(
          acceptLanguage: 'en-US',
          languages: ['en-US'],
          timezone: 'America/New_York',
          chrome: false,
        ),
      ),
    );
    expect(other[GuardCheckId.chrome].status, GuardCheckStatus.unknown);
  });

  test('an unexpected locale or automatic timezone needs attention', () {
    final status = _resolve(
      MacEnvironmentState(
        snapshot: _system(
          extra: const {'locale': 'en_GB', 'autoTimezone': true},
        ),
        detectedExitProfile: _newYork,
      ),
    );
    expect(status[GuardCheckId.language].expected, 'en_US');
    expect(status[GuardCheckId.timezone].status, GuardCheckStatus.warning);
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

    expect(status[GuardCheckId.chrome].status, GuardCheckStatus.unknown);
    expect(status[GuardCheckId.chrome].actual, 'en-US');
    expect(status.chromeFollowsSystem, isTrue);
    expect(status.tone, AiGuardTone.idle);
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
    expect(picked[GuardCheckId.chrome].status, GuardCheckStatus.unknown);

    final other = _resolve(
      state(mode: ChromeLanguageMode.profile, picked: 'Work'),
    );
    expect(other[GuardCheckId.chrome].expected, 'en-US');

    final forced = _resolve(state(policy: const ['en-US', 'en']));
    expect(forced[GuardCheckId.chrome].status, GuardCheckStatus.unknown);
    expect(forced[GuardCheckId.chrome].actual, 'en-US');
  });

  test('without an AI exit abroad nothing is compared, whatever was applied '
      'before, and the headline says why', () {
    final strings = lookupAppLocalizations(const Locale('en'));
    final applied = MacEnvironmentState(
      snapshot: _system(
        timezone: 'Asia/Shanghai',
        language: 'zh-Hans-CN',
        chromePolicy: null,
        journal: EnvironmentJournal(
          original: const {'timezone': 'Asia/Shanghai'},
          target: const {'timezone': 'Europe/London'},
          region: 'UK',
        ),
      ),
      observation: _observed(),
      prefs: const EnvironmentGuardPrefs(enabled: true),
    );

    final none = _resolve(applied);
    expect(none.tone, AiGuardTone.idle);
    expect(none.exit, GuardExitState.none);
    expect(none.issues, 0);
    for (final id in [
      GuardCheckId.exit,
      GuardCheckId.timezone,
      GuardCheckId.language,
      GuardCheckId.chrome,
    ]) {
      expect(none[id].status, GuardCheckStatus.unknown);
      expect(none[id].expected, isNull);
    }
    expect(none[GuardCheckId.timezone].actual, 'Asia/Shanghai');
    expect(none.headline(strings), 'No AI exit abroad');

    final resolving = _resolve(applied.copyWith(observing: true));
    expect(resolving.exit, GuardExitState.resolving);
    expect(resolving.headline(strings), 'Checking the AI exit…');
    expect(
      _resolve(applied.copyWith(observation: null)).exit,
      GuardExitState.resolving,
    );

    final stopped = _resolve(applied, running: false);
    expect(stopped.exit, GuardExitState.stopped);
    expect(stopped.headline(strings), 'Proxy off');

    final off = _resolve(
      applied.copyWith(prefs: const EnvironmentGuardPrefs()),
      running: false,
    );
    expect(off.headline(strings), 'Auto-match is off');

    final found = _resolve(applied.copyWith(detectedExitProfile: _newYork));
    expect(found.exit, GuardExitState.found);
    expect(found.headline(strings), strings.macEnvStatusAttention);
  });

  test(
    'neither desired guard settings nor a system proxy are live evidence',
    () {
      final state = MacEnvironmentState(
        snapshot: _system(),
        detectedExitProfile: _newYork,
        observation: _observed(),
        dns: const ['198.18.0.2'],
        browserCheck: _browser,
        prefs: const EnvironmentGuardPrefs(enabled: true),
      );
      for (final network in [
        _guarded,
        const GuardNetworkChecks(tun: true, ipv6Off: true, systemProxy: true),
      ]) {
        final unknown = _resolve(state, network: network);
        expect(unknown.tone, AiGuardTone.attention);
        expect(unknown[GuardCheckId.tun].status, GuardCheckStatus.unknown);
        expect(unknown[GuardCheckId.ipv6].status, GuardCheckStatus.unknown);
        expect(unknown[GuardCheckId.dns].status, GuardCheckStatus.unknown);
        expect(unknown.dnsOwner, GuardDnsOwner.unknown);
      }
      final live = state.copyWith(
        dnsPath: _path,
        proxies: const MacProxyObservation(),
      );
      expect(
        _resolve(live, network: _guarded, running: false).tone,
        AiGuardTone.idle,
      );
      expect(
        _resolve(
          live.copyWith(prefs: const EnvironmentGuardPrefs()),
          network: _guarded,
        ).tone,
        AiGuardTone.idle,
      );
      expect(_resolve(live, network: _guarded).tone, AiGuardTone.protected);
      for (final sample in [
        const AiRouteSample(sampled: true),
        const AiRouteSample(sampled: true, unknownCount: 1),
      ]) {
        final incomplete = AiExitObservation(
          checkedAt: DateTime.now(),
          proxyRunning: true,
          mixedPort: 7890,
          traces: _observed().traces,
          routeSample: sample,
        );
        expect(
          _resolve(
            live.copyWith(observation: incomplete),
            network: _guarded,
          ).tone,
          AiGuardTone.attention,
        );
      }
      final noTun = _resolve(
        state.copyWith(
          dnsPath: const MacDnsPath(
            core: (
              tun: false,
              ipv6Off: false,
              device: '',
              resolvers: <String>[],
            ),
            routes: {'198.18.0.2': 'utun72'},
          ),
        ),
        network: _guarded,
      );
      expect(noTun[GuardCheckId.tun].status, GuardCheckStatus.warning);
      expect(noTun[GuardCheckId.ipv6].status, GuardCheckStatus.warning);
      expect(noTun[GuardCheckId.dns].status, GuardCheckStatus.warning);
      expect(noTun.dnsOwner, GuardDnsOwner.otherTun);
    },
  );

  test('resolver and route must both match this Core', () {
    for (final (routes, expected) in <(Map<String, String?>, GuardDnsOwner)>[
      ({'198.18.0.2': 'utun45'}, GuardDnsOwner.tun),
      ({'198.18.0.2': 'utun46'}, GuardDnsOwner.otherTun),
      ({'198.18.0.2': 'en0'}, GuardDnsOwner.system),
      ({'198.18.0.2': 'utun45', '192.0.2.1': 'en0'}, GuardDnsOwner.mixed),
      ({'198.18.0.2': null}, GuardDnsOwner.unknown),
      ({'198.18.0.3': 'utun45'}, GuardDnsOwner.unknown),
    ]) {
      final state = MacEnvironmentState(
        dnsPath: MacDnsPath(core: _core, routes: routes),
      );
      final status = _resolve(state, network: _guarded);
      expect(status.dnsOwner, expected);
      expect(
        status[GuardCheckId.dns].status == GuardCheckStatus.ok,
        expected == GuardDnsOwner.tun,
      );
    }
  });

  test('the checklist distinguishes lower priority DNS from unknown order', () {
    const config = '''
resolver #1
  nameserver[0] : 198.18.0.2
  flags : Supplemental, Request A records
  reach : 0x00000002
  order : 1
resolver #2
  nameserver[0] : 192.0.2.1
  if_index : 3 (en0)
  flags : Request A records
  reach : 0x00000002
  order : 200000
''';
    for (final (order, owner, expected) in [
      ('200000', GuardDnsOwner.preferredTun, GuardCheckStatus.ok),
      ('1', GuardDnsOwner.mixed, GuardCheckStatus.warning),
      ('?', GuardDnsOwner.unknown, GuardCheckStatus.unknown),
    ]) {
      final result = _resolve(
        MacEnvironmentState(
          dnsPath: MacDnsPath(
            core: _core,
            plan: parseMacDnsPlan(config.replaceFirst('200000', order)),
            routes: const {'198.18.0.2': 'utun45', '192.0.2.1': 'en0'},
          ),
        ),
      );
      expect(result.dnsOwner, owner);
      expect(result[GuardCheckId.dns].status, expected);
    }
  });

  test(
    'a background helper is neutral and confirmed ownership is an error',
    () {
      const helpers = MacProxyObservation(helpers: ['easyAI', 'Clash Verge']);
      final state = MacEnvironmentState(
        snapshot: _system(),
        detectedExitProfile: _newYork,
        observation: _observed(),
        dnsPath: _path,
        browserCheck: _browser,
        proxies: helpers,
        prefs: const EnvironmentGuardPrefs(enabled: true),
      );
      expect(_resolve(state, network: _guarded).tone, AiGuardTone.protected);
      final unverified = _resolve(
        state.copyWith(proxies: const MacProxyObservation(available: false)),
        network: _guarded,
      );
      expect(unverified.tone, AiGuardTone.attention);
      expect(
        unverified[GuardCheckId.conflicts].status,
        GuardCheckStatus.unknown,
      );
      final other = state.copyWith(
        proxies: const MacProxyObservation(
          confirmed: ['easyAI'],
          possible: ['Surge'],
        ),
      );
      expect(
        _resolve(other, network: _guarded)[GuardCheckId.conflicts].status,
        GuardCheckStatus.warning,
      );
      final occupied = _resolve(
        other,
        network: const GuardNetworkChecks(
          tun: true,
          ipv6Off: true,
          systemProxy: true,
          guarded: true,
          aiExit: 'node',
        ),
      );
      expect(occupied.tone, AiGuardTone.attention);
      expect(occupied[GuardCheckId.conflicts].status, GuardCheckStatus.error);
      expect(
        occupied.reviewHeadline(lookupAppLocalizations(const Locale('en'))),
        'System proxy points to easyAI',
      );
    },
  );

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
      proxies: const MacProxyObservation(possible: ['Clash Verge', 'Surge']),
    );
    final conflict = _resolve(crowded);
    expect(conflict.tone, AiGuardTone.attention);
    expect(conflict[GuardCheckId.conflicts].status, GuardCheckStatus.warning);
    expect(conflict[GuardCheckId.conflicts].actual, 'Clash Verge, Surge');

    final elsewhere = _resolve(crowded, running: false);
    expect(elsewhere.tone, AiGuardTone.idle);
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
        proxies: const MacProxyObservation(possible: ['Surge']),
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
