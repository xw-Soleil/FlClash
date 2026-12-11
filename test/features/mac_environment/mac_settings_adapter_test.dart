import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'fixture.dart';

void main() {
  late Fixture f;
  late ProcessMacSettingsAdapter mac;
  late List<List<String>> calls;
  late Map<String, String> output;
  late Set<String> failing;
  late List<String?> inputs;
  const service = "Office's Wi-Fi";
  final messageError = throwsA(isA<MessageException>());

  setUp(() {
    f = Fixture();
    calls = [];
    inputs = [];
    output = {
      '-listallnetworkservices':
          'An asterisk marks disabled services.\nWi-Fi\n*Ethernet\n$service',
    };
    failing = {};
    mac = ProcessMacSettingsAdapter(
      chromeDir: f.dir.path,
      zoneinfoDir: f.dir.path,
      localtime: p.join(f.dir.path, 'localtime'),
      isMacOS: true,
      runner: (cmd, args, {input}) async {
        calls.add([cmd, ...args]);
        inputs.add(input);
        final key = switch (p.basename(cmd)) {
          'networksetup' => args.first,
          'defaults' => args.last,
          _ => p.basename(cmd),
        };
        return ProcessResult(
          1,
          failing.contains(key) ? 1 : 0,
          output[key] ?? '',
          failing.contains(key) ? 'error ${output[key]}' : '',
        );
      },
    );
  });

  test(
    'reads time zone symlink, OpenStep languages, booleans and unset preferences',
    () async {
      final link = Link(mac.localtime);
      await link.create('/var/db/timezone/zoneinfo.default/Asia/Tokyo');
      expect(await mac.read('timezone'), 'Asia/Tokyo');
      await link.update('/usr/share/zoneinfo/Europe/Berlin');
      expect(await mac.read('timezone'), 'Europe/Berlin');
      await link.update('/other/file');
      await expectLater(mac.read('timezone'), messageError);
      output['AppleLanguages'] = '(en, "en-US")';
      output['plutil'] = '["en","en-US"]';
      expect(await mac.read('languages'), ['en', 'en-US']);
      expect(inputs.last, output['AppleLanguages']);
      expect(calls.last, [
        '/usr/bin/plutil',
        '-convert',
        'json',
        '-o',
        '-',
        '--',
        '-',
      ]);
      output['plutil'] = '42';
      await expectLater(mac.read('languages'), messageError);
      output['AppleLocale'] = 'fr_CA';
      expect(await mac.read('locale'), 'fr_CA');
      failing.add('AppleLocale');
      await expectLater(mac.read('locale'), messageError);
      output['AppleLocale'] = 'The domain/default pair does not exist';
      expect(await mac.read('locale'), isNull);
      for (final val in ['yes', 'false', '1', '0', 'TRUE', 'NO']) {
        output['Active'] = val;
        expect(
          await mac.read('autoTimezone'),
          ['yes', '1', 'TRUE'].contains(val),
        );
      }
      output['Active'] = 'broken';
      await expectLater(mac.read('autoTimezone'), messageError);
      await expectLater(mac.read('networkTime'), messageError);
      await expectLater(mac.read('other'), messageError);
      expect(calls.where((cmd) => cmd.first.endsWith('/osascript')), isEmpty);
    },
  );

  test(
    'validates services and reads DNS without losing IPv6 and automatic DNS',
    () async {
      expect(await mac.listNetworkServices(), ['Wi-Fi', service]);
      output['-getdnsservers'] = "There aren't any DNS Servers set on Wi-Fi.";
      expect(await mac.read('dns:Wi-Fi'), isEmpty);
      output['-getdnsservers'] = '::1\n8.8.8.8';
      expect(await mac.read('dns:$service'), ['::1', '8.8.8.8']);
      output['-getdnsservers'] = '';
      await expectLater(mac.read('dns:Wi-Fi'), messageError);
      output['-getdnsservers'] = '** Error: invalid service';
      await expectLater(mac.read('dns:Wi-Fi'), messageError);
      await expectLater(mac.read('dns:missing'), messageError);
    },
  );

  test(
    'batches consecutive admin commands, preserves user boundaries and quotes each argument',
    () async {
      final zone = File(p.join(f.dir.path, 'Europe', 'London'));
      await zone.create(recursive: true);
      await mac.writeMany({
        'autoTimezone': false,
        'timezone': 'Europe/London',
        'dns:$service': ['::1'],
        'languages': ['en-GB', 'en'],
        'networkTime': true,
      });
      final prompts = calls
          .where((args) => args.first.endsWith('/osascript'))
          .toList();
      expect(prompts, hasLength(2));
      final script = prompts.first.last;
      const prefix = 'do shell script ';
      const suffix = ' with administrator privileges';
      final promptAt = script.indexOf(' with prompt ');
      final shell =
          jsonDecode(script.substring(prefix.length, promptAt)) as String;
      expect(
        jsonDecode(
          script.substring(
            promptAt + ' with prompt '.length,
            script.length - suffix.length,
          ),
        ),
        currentAppLocalizations.macEnvAdminPromptTimezone('Europe/London'),
      );
      expect(
        prompts.last.last,
        contains(jsonEncode(currentAppLocalizations.macEnvAdminPrompt)),
      );
      expect(shell, startsWith('export LC_ALL=C LANG=C; '));
      expect(
        shell,
        contains("'/usr/sbin/systemsetup' '-settimezone' 'Europe/London'"),
      );
      expect(shell, contains(r"'Office'\''s Wi-Fi' '::1'"));
      expect(shell, endsWith("killall -HUP mDNSResponder; exit 0'"));
      expect(prompts.last.last, contains('-setusingnetworktime'));
      expect(calls.singleWhere((args) => args.first == '/usr/bin/defaults'), [
        '/usr/bin/defaults',
        'write',
        '-g',
        'AppleLanguages',
        '-array',
        'en-GB',
        'en',
      ]);
      await mac.write('dns:Wi-Fi', <String>[]);
      expect(calls.last.last, contains("'Empty'"));
      await mac.write('autoTimezone', null);
      expect(calls.last.last, contains("'delete'"));
      await mac.write('locale', 'ja_JP');
      expect(calls.last, [
        '/usr/bin/defaults',
        'write',
        '-g',
        'AppleLocale',
        '-string',
        'ja_JP',
      ]);
      await mac.write('languages', null);
      expect(calls.last, [
        '/usr/bin/defaults',
        'delete',
        '-g',
        'AppleLanguages',
      ]);
      await mac.write('networkTime', false);
      expect(calls.last.last, contains("'off'"));
    },
  );

  test(
    'rejects invalid values before privilege elevation and tracks a cancelled batch',
    () async {
      for (final entry in {
        'dns:Wi-Fi': ['@host'],
        'dns:missing': [],
        'timezone': '../unsafe',
        'networkTime': 'yes',
        'autoTimezone': 1,
        'locale': true,
        'chrome:Default': 42,
        'unknown': null,
      }.entries) {
        await expectLater(
          mac.write(entry.key, entry.value),
          throwsA(isA<Exception>()),
        );
      }
      await expectLater(mac.write('timezone', 'America/Absent'), messageError);
      expect(calls.where((cmd) => cmd.first.endsWith('/osascript')), isEmpty);
      failing.add('osascript');
      await expectLater(
        mac.writeMany({
          'autoTimezone': false,
          'networkTime': true,
          'languages': ['de'],
        }),
        throwsA(
          isA<MacWriteFailure>().having((e) => e.attempted, 'attempted', [
            'autoTimezone',
            'networkTime',
          ]),
        ),
      );
      expect(calls.where((cmd) => cmd.first.endsWith('/defaults')), isEmpty);
    },
  );

  test(
    'edits just the selected Chrome profile and refuses symlinks and dangling locks',
    () async {
      final profile = Directory(p.join(f.dir.path, 'Default'))..createSync();
      final file = File(p.join(profile.path, 'Preferences'));
      final original = {
        'other': 42,
        'intl': {'accept_languages': 'en'},
      };
      file.writeAsStringSync(jsonEncode(original));
      Directory(p.join(f.dir.path, 'Profile 9')).createSync();
      expect(mac.listChromeProfiles(), ['Default']);
      await mac.write('chrome:Default', 'de-DE,de');
      expect(await mac.read('chrome:Default'), 'de-DE,de');
      expect((file.statSync().mode & 0x1ff), 0x180);
      final lock = Link(p.join(f.dir.path, 'SingletonLock'))
        ..createSync('gone-123');
      await expectLater(
        mac.write('chrome:Default', null),
        throwsA(predicate((e) => e.toString().contains('⌘Q'))),
      );
      lock.deleteSync();
      await mac.write('chrome:Default', null);
      expect(jsonDecode(file.readAsStringSync()), original);
      expect(await mac.read('chrome:Default'), isNull);
      Link(p.join(f.dir.path, 'Profile 1')).createSync(profile.path);
      final prefLink = Link(p.join(f.dir.path, 'Profile 9', 'Preferences'))
        ..createSync(file.path);
      for (final name in ['../Default', 'Profile 1', 'Profile 9']) {
        await expectLater(mac.read('chrome:$name'), messageError);
      }
      expect(mac.listChromeProfiles(), ['Default']);
      prefLink.deleteSync();
      expect(
        f.dir.listSync().where(
          (e) => p.basename(e.path).startsWith('.environment-'),
        ),
        isEmpty,
      );
      expect(
        ProcessMacSettingsAdapter(
          chromeDir: p.join(f.dir.path, 'missing'),
        ).listChromeProfiles(),
        isEmpty,
      );
    },
  );

  test(
    'read-only host rejects mutations; advisory app detection never blocks recovery',
    () async {
      final safe = ProcessMacSettingsAdapter(
        readOnly: true,
        isMacOS: false,
        chromeDir: f.dir.path,
      );
      await expectLater(safe.write('locale', 'en_US'), messageError);
      await expectLater(
        safe.writeManyDetached({'autoTimezone': true}),
        messageError,
      );
      expect(await safe.detectRunningAiApps(), isEmpty);
      output['ps'] =
          '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\n/path/Claude\n/path/Claude Helper';
      expect(await mac.detectRunningAiApps(), ['Claude', 'Google Chrome']);
      failing.add('ps');
      expect(await mac.detectRunningAiApps(), isEmpty);
    },
  );

  test(
    'system and explicit DNS probes isolate failures and accept only IP answers',
    () async {
      output['dscacheutil'] = 'name: example.com\nip_address: 192.0.2.1';
      output['dig'] = 'alias.example.com.\n192.0.2.2\n192.0.2.2';
      final results = await mac.testDnsResolution(['::1', '::1']);
      expect(results.map((r) => r.server), ['', '::1']);
      expect(results.first.answers, ['192.0.2.1']);
      expect(results.last.answers, ['192.0.2.2']);
      expect(calls.last, contains('@::1'));
      output['dig'] = '';
      expect((await mac.testDnsResolution(['::1'])).last.error, isNotNull);
      failing.add('dscacheutil');
      expect((await mac.testDnsResolution([])).single.error, contains('error'));
      await expectLater(mac.testDnsResolution(['host']), messageError);
    },
  );

  test(
    'policy uses plutil and validated user defaults, even with Chrome running',
    () async {
      Link(p.join(f.dir.path, 'SingletonLock')).createSync('running');
      output['ForcedLanguages'] = '(en, "en-US")';
      output['plutil'] = '["en","en-US"]';
      expect(await mac.read('chromePolicy'), ['en', 'en-US']);
      expect(inputs.last, output['ForcedLanguages']);
      await mac.write('chromePolicy', ['zh-Hant-TW', 'zh']);
      expect(calls.last, [
        '/usr/bin/defaults',
        'write',
        'com.google.Chrome',
        'ForcedLanguages',
        '-array',
        'zh-Hant-TW',
        'zh',
      ]);
      for (final value in [
        'en',
        ['-x'],
        ['en;quit'],
        [42],
        ['en-us-GB-US-CN'],
      ]) {
        await expectLater(mac.write('chromePolicy', value), messageError);
      }
      failing.add('ForcedLanguages');
      await expectLater(mac.write('chromePolicy', null), messageError);
      output['ForcedLanguages'] = 'does not exist';
      expect(await mac.read('chromePolicy'), isNull);
      await mac.write('chromePolicy', []);
      expect(calls.last, [
        '/usr/bin/defaults',
        'delete',
        'com.google.Chrome',
        'ForcedLanguages',
      ]);
      expect(calls.any((call) => call.first.endsWith('osascript')), false);
    },
  );

  test(
    'preset apply and full restore each take one elevation and leave network time alone',
    () async {
      final zone = File(p.join(f.dir.path, 'Europe', 'London'));
      zone.createSync(recursive: true);
      final link = Link(mac.localtime)..createSync('/zoneinfo/Europe/Paris');
      File(p.join(f.dir.path, 'Europe', 'Paris')).createSync();
      var auto = true;
      var dns = "There aren't any DNS Servers set on Wi-Fi.";
      var locale = 'fr_FR';
      var languages = ['fr'];
      List<String>? policy;
      final scripts = <String>[];
      final simulated = ProcessMacSettingsAdapter(
        zoneinfoDir: f.dir.path,
        localtime: link.path,
        isMacOS: true,
        runner: (cmd, args, {input}) async {
          var stdout = '';
          if (cmd.endsWith('/osascript')) {
            final script = args.last;
            scripts.add(script);
            if (script.contains('-settimezone')) {
              final restore = script.contains('Europe/Paris');
              link.updateSync(
                restore ? '/zoneinfo/Europe/Paris' : '/zoneinfo/Europe/London',
              );
              auto = restore;
            }
            if (script.contains('-setdnsservers')) {
              dns = script.contains("'Empty'")
                  ? "There aren't any DNS Servers set on Wi-Fi."
                  : '1.1.1.1';
            }
          } else if (cmd.endsWith('/networksetup')) {
            stdout = args.first == '-listallnetworkservices'
                ? 'Network services\nWi-Fi'
                : dns;
          } else if (cmd.endsWith('/plutil')) {
            stdout = input!;
          } else if (args.first == 'read') {
            if (args.last == 'ForcedLanguages' && policy == null) {
              return ProcessResult(1, 1, '', 'does not exist');
            }
            stdout = switch (args.last) {
              'Active' => auto ? '1' : '0',
              'AppleLanguages' => jsonEncode(languages),
              'AppleLocale' => locale,
              'ForcedLanguages' => jsonEncode(policy),
              _ => throw StateError(args.last),
            };
          } else {
            switch (args[2]) {
              case 'AppleLanguages':
                languages = args.sublist(4);
              case 'AppleLocale':
                locale = args.last;
              case 'ForcedLanguages':
                policy = args.first == 'delete' ? null : args.sublist(4);
            }
          }
          return ProcessResult(1, 0, stdout, '');
        },
      );
      final controller = MacEnvironmentController(f.dir.path, simulated);
      await controller.current();
      expect(scripts, isEmpty);
      await controller.applyRegion(
        EnvironmentRegion.uk,
        chromeProfile: 'Default',
      );
      final snapshot = await controller.current();
      expect(snapshot.values.containsKey('networkTime'), false);
      expect(snapshot.journal.original.containsKey('networkTime'), false);
      expect(snapshot.journal.original['chromePolicy'], isNull);
      expect(snapshot.values['chromePolicy'], ['en-GB', 'en']);
      expect(scripts, hasLength(1));
      expect(scripts.single, isNot(contains('networktime')));
      expect(
        scripts.single.indexOf('com.apple.timezone.auto'),
        lessThan(scripts.single.indexOf('-settimezone')),
      );
      await controller.setServiceDns('Wi-Fi', '1.1.1.1');
      scripts.clear();
      await controller.restore();
      expect(scripts, hasLength(1));
      final script = scripts.single;
      final flags = [
        '-setdnsservers',
        '-settimezone',
        'verify-timezone',
        'com.apple.timezone.auto',
        'dscacheutil -flushcache',
      ];
      for (final flag in flags) {
        expect(script, contains(flag));
      }
      final offsets = flags.map(script.indexOf).toList();
      expect(offsets, orderedEquals(offsets.toList()..sort()));
      expect(script, isNot(contains('networktime')));
      expect((await controller.current()).journal.original, isEmpty);
    },
  );

  test(
    'a detached batch starts one prompt without waiting and rejects what it cannot elevate',
    () async {
      File(p.join(f.dir.path, 'Europe', 'Paris')).createSync(recursive: true);
      final started = <List<String>>[];
      final detached = ProcessMacSettingsAdapter(
        zoneinfoDir: f.dir.path,
        localtime: mac.localtime,
        isMacOS: true,
        runner: (cmd, args, {input}) async {
          calls.add([cmd, ...args]);
          return ProcessResult(1, 0, 'Network services\nWi-Fi', '');
        },
        detach: (cmd, args) async => started.add([cmd, ...args]),
      );
      await detached.writeManyDetached({});
      expect(started, isEmpty);
      await detached.writeManyDetached({
        'dns:Wi-Fi': <String>[],
        'timezone': 'Europe/Paris',
        'autoTimezone': true,
      });
      expect(calls.where((cmd) => cmd.first.endsWith('/osascript')), isEmpty);
      expect(started.single.first, '/usr/bin/osascript');
      final script = started.single.last;
      final flags = [
        '-setdnsservers',
        '-settimezone',
        'verify-timezone',
        'com.apple.timezone.auto',
        'dscacheutil -flushcache',
        'with prompt',
        'with administrator privileges',
      ];
      final offsets = flags.map(script.indexOf).toList();
      expect(offsets, everyElement(isNonNegative));
      expect(offsets, orderedEquals(offsets.toList()..sort()));
      await expectLater(
        detached.writeManyDetached({'locale': 'fr_FR'}),
        messageError,
      );
      await expectLater(
        detached.writeManyDetached({'timezone': 'America/Absent'}),
        messageError,
      );
      expect(started, hasLength(1));
    },
  );

  test(
    'process scans match whole basenames, group aliases and exclude FlClash',
    () async {
      output['ps'] = [
        '/bin/codex',
        '/bin/Claude',
        '/bin/claude',
        'Claude',
        'ChatGPT',
        'Cursor',
        'Google Chrome',
        'Arc',
        'Brave Browser',
        'Claude Helper',
        'clash-verge',
        'CLASH-VERGE-SERVICE',
        'verge-mihomo-alpha',
        'ClashX',
        'ClashX Pro',
        'Surge',
        'Stash',
        'easyAI',
        'easyai-engine',
        'mihomo',
        'sing-box',
        'v2ray',
        'xray',
        'FlClash',
        'FlClashCore',
        'not-mihomo',
      ].join('\n');
      expect(await mac.detectRunningAiApps(), [
        'Claude',
        'Claude Code',
        'ChatGPT',
        'Codex',
        'Cursor',
        'Google Chrome',
        'Arc',
        'Brave Browser',
      ]);
      expect(await mac.detectConflictProxyApps(), [
        'Clash Verge',
        'ClashX',
        'ClashX Pro',
        'easyAI',
        'mihomo',
        'sing-box',
        'Stash',
        'Surge',
        'v2ray',
        'xray',
      ]);
      output['ps'] = 'FlClashCore\nFlClash';
      expect(await mac.detectConflictProxyApps(), isEmpty);
    },
  );

  test('Claude desktop, its helpers and every kind of Claude Code are found '
      'by path; other programs that only mention them are not', () {
    const paths = '''
  101 /Applications/Claude.app/Contents/MacOS/Claude
  102 /Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)
  103 /Users/me/Library/Application Support/Claude/claude-code/2.1.0/claude.app/Contents/MacOS/claude
  104 /opt/homebrew/bin/claude
  105 /Users/me/.local/share/claude/versions/2.1.3
  106 /usr/bin/codesign
  107 /opt/homebrew/bin/node
  108 /bin/zsh
  109 /Applications/FlClash.app/Contents/MacOS/FlClash
''';
    const commands = '''
  106 /usr/bin/codesign -v /Applications/Claude.app/Contents/MacOS/Claude
  107 node /opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js
  108 /bin/zsh -c grep @anthropic-ai/claude-code/cli.js
''';
    expect(claudeProcesses(paths, commands, except: 109), {
      101: claudeDesktopLabel,
      102: claudeDesktopLabel,
      103: claudeCodeLabel,
      104: claudeCodeLabel,
      105: claudeCodeLabel,
      107: claudeCodeLabel,
    });
    expect(claudeProcesses(paths, commands, except: 104), isNot(contains(104)));
  });

  test('Claude is killed at once with no request to quit, and nothing runs '
      'when it is not there or the host is not a Mac', () async {
    final killed = <List<String>>[];
    var running =
        '  201 /Applications/Claude.app/Contents/MacOS/Claude\n'
        '  202 /opt/homebrew/bin/claude';
    final adapter = ProcessMacSettingsAdapter(
      isMacOS: true,
      runner: (cmd, args, {input}) async {
        if (cmd == '/bin/kill') killed.add(args);
        final body = cmd == '/bin/ps' && args.last == 'pid=,comm='
            ? running
            : '';
        return ProcessResult(1, 0, body, '');
      },
    );
    expect(await adapter.killClaudeApps(), [
      claudeDesktopLabel,
      claudeCodeLabel,
    ]);
    expect(killed, [
      ['-9', '201', '202'],
    ]);
    running = '  300 /bin/zsh';
    expect(await adapter.killClaudeApps(), isEmpty);
    expect(killed, hasLength(1));
    expect(
      await ProcessMacSettingsAdapter(isMacOS: false).killClaudeApps(),
      isEmpty,
    );
  });

  test(
    'termination is opt-in, desktop-only and falls back to exact process matching',
    () async {
      output['ps'] = '/bin/ChatGPT\nClaude Helper';
      failing.addAll(['osascript', 'pkill']);
      expect(
        await mac.terminateAiDesktopApps([
          'Chrome',
          'Arc',
          'Cursor',
          'Claude Code',
          'codex',
          'ChatGPT',
          'Claude',
          'Claude',
        ]),
        ['Claude', 'ChatGPT'],
      );
      expect(calls.where((args) => args.first.endsWith('pkill')), [
        ['/usr/bin/pkill', '-x', 'ChatGPT'],
      ]);
      expect(
        calls.where((args) => args.first.endsWith('osascript')),
        hasLength(2),
      );
      final denied = ProcessMacSettingsAdapter(
        isMacOS: true,
        runner: (cmd, args, {input}) async => cmd.endsWith('pkill')
            ? ProcessResult(1, 2, '', 'permission denied')
            : ProcessResult(1, 0, 'Claude', ''),
      );
      await expectLater(
        denied.terminateAiDesktopApps(['Claude']),
        messageError,
      );
      final safe = ProcessMacSettingsAdapter(readOnly: true);
      await expectLater(safe.terminateAiDesktopApps(['Claude']), messageError);
      expect(
        await ProcessMacSettingsAdapter(
          isMacOS: false,
        ).terminateAiDesktopApps(['ChatGPT']),
        isEmpty,
      );
    },
  );

  test(
    'disabled services need no elevation and failed queries are cleared with active services',
    () async {
      final queries = <List<String>>[];
      final scripts = <String>[];
      final adapter = ProcessMacSettingsAdapter(
        runner: (cmd, args, {input}) async {
          if (cmd.endsWith('/osascript')) {
            scripts.add(args.last);
          } else if (args.first == '-listallnetworkservices') {
            return ProcessResult(1, 0, 'Network services\nWi-Fi\nUSB\nVPN', '');
          } else {
            queries.add(args);
            if (args.last == 'VPN') {
              throw const ProcessException('networksetup', []);
            }
            final enabled =
                args.last == 'USB' && args.first == '-getautoproxyurl';
            return ProcessResult(
              1,
              0,
              'Server: example.test\nEnabled: ${enabled ? 'YES' : 'No'}',
              '',
            );
          }
          return ProcessResult(1, 0, '', '');
        },
      );
      await adapter.clearSystemProxies(
        await adapter.servicesWithActiveSystemProxy(['Wi-Fi']),
      );
      expect(scripts, isEmpty);
      expect(queries.map((q) => q.first), [
        '-getwebproxy',
        '-getsecurewebproxy',
        '-getsocksfirewallproxy',
        '-getautoproxyurl',
      ]);
      final active = await adapter.servicesWithActiveSystemProxy([
        'Wi-Fi',
        'USB',
        'VPN',
      ]);
      expect(active, ['USB', 'VPN']);
      await adapter.clearSystemProxies(active);
      expect(scripts.single, isNot(contains('Wi-Fi')));
      expect(scripts.single, contains("'USB'"));
      expect(scripts.single, contains("'VPN'"));
    },
  );

  test(
    'proxy cleanup validates all names before a single shell-quoted admin batch',
    () async {
      await mac.clearSystemProxies([]);
      expect(calls, isEmpty);
      await expectLater(
        mac.clearSystemProxies(['Wi-Fi', 'stale']),
        messageError,
      );
      await mac.clearSystemProxies([service, 'Wi-Fi', service]);
      final script = calls
          .singleWhere((args) => args.first.endsWith('osascript'))
          .last;
      for (final name in ['web', 'secureweb', 'socksfirewall', 'auto']) {
        expect('-set${name}proxystate'.allMatches(script), hasLength(2));
      }
      expect(script, contains('Office'));
      await expectLater(
        ProcessMacSettingsAdapter(readOnly: true).clearSystemProxies(['Wi-Fi']),
        messageError,
      );
    },
  );

  test('process runner delivers piped stdin, stdout and exit status', () async {
    final result = await runMacCommand('/bin/cat', [], input: '(de, en)');
    expect(result.exitCode, 0);
    expect(result.stdout, '(de, en)');
    expect(result.stderr, isEmpty);
  });
}
