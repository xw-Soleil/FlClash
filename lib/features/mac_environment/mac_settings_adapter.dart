import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:path/path.dart' as p;

typedef ProcessRunner =
    Future<ProcessResult> Function(
      String executable,
      List<String> args, {
      String? input,
    });

Future<ProcessResult> runMacCommand(
  String executable,
  List<String> args, {
  String? input,
}) async {
  final process = await Process.start(
    executable,
    args,
    environment: {'LC_ALL': 'C', 'LANG': 'C'},
  );
  final output = process.stdout.transform(utf8.decoder).join();
  final errors = process.stderr.transform(utf8.decoder).join();
  if (input != null) process.stdin.write(input);
  await process.stdin.close();
  final status = process.exitCode;
  final exitCode = executable == '/usr/bin/dscacheutil'
      ? await status.timeout(
          const Duration(seconds: 5),
          onTimeout: () async {
            process.kill();
            await status;
            throw MessageException(currentAppLocalizations.timeout);
          },
        )
      : await status;
  return ProcessResult(process.pid, exitCode, await output, await errors);
}

class MacWriteFailure implements Exception {
  MacWriteFailure(this.cause, this.attempted, [this.captured = const {}]);
  final Object cause;
  final List<String> attempted;
  final Map<String, Object?> captured;
  @override
  String toString() => cause.toString();
}

abstract class MacSettingsAdapter {
  Future<bool> hasTimezone(String timezone) async => true;
  Future<List<String>> servicesWithActiveSystemProxy(
    List<String> services,
  ) async => services;
  Future<List<String>> listNetworkServices();
  List<String> listChromeProfiles();
  Future<void> preflight(List<String> keys);
  Future<Object?> read(String key);
  Future<void> write(String key, Object? value);
  Future<void> writeMany(Map<String, Object?> values) async {
    final attempted = <String>[];
    try {
      for (final entry in values.entries) {
        if (entry.key == 'autoTimezone' &&
            attempted.contains('timezone') &&
            await read('timezone') != values['timezone']) {
          throw MessageException(
            currentAppLocalizations.macEnvVerifyFailed('timezone'),
          );
        }
        attempted.add(entry.key);
        await write(entry.key, entry.value);
      }
    } catch (error) {
      throw MacWriteFailure(error, attempted);
    }
  }

  Future<List<String>> detectRunningAiApps();
  Future<List<String>> detectConflictProxyApps();
  Future<List<String>> terminateAiDesktopApps(List<String> apps);
  Future<void> clearSystemProxies(List<String> services);
  Future<Map<String, Object?>> writeManyAndCapture(
    Map<String, Object?> values,
  ) async {
    final captured = <String, Object?>{
      if (values.containsKey('networkTime'))
        'networkTime': await read('networkTime'),
    };
    try {
      await writeMany(values);
      if (captured.isNotEmpty &&
          await read('networkTime') != values['networkTime']) {
        throw MessageException(
          currentAppLocalizations.macEnvVerifyFailed('networkTime'),
        );
      }
    } catch (error) {
      throw MacWriteFailure(
        error,
        error is MacWriteFailure ? error.attempted : values.keys.toList(),
        captured,
      );
    }
    return captured;
  }

  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  });
}

bool validChromeProfile(String name) =>
    RegExp(r'^(Default|Profile [0-9]+)$').hasMatch(name);

class ProcessMacSettingsAdapter extends MacSettingsAdapter {
  ProcessMacSettingsAdapter({
    this.runner = runMacCommand,
    String? chromeDir,
    this.zoneinfoDir = '/usr/share/zoneinfo',
    this.localtime = '/etc/localtime',
    bool? isMacOS,
    this.readOnly = false,
  }) : _chromeDir = chromeDir,
       isMacOS = isMacOS ?? Platform.isMacOS;

  final ProcessRunner runner;
  final String? _chromeDir;
  late final String chromeDir =
      _chromeDir ??
      p.join(
        Platform.environment['HOME'] ?? (throw _invalid('HOME')),
        'Library',
        'Application Support',
        'Google',
        'Chrome',
      );
  final String zoneinfoDir;
  final String localtime;
  final bool isMacOS;
  final bool readOnly;
  static const _auto = '/Library/Preferences/com.apple.timezone.auto';
  static const _ns = '/usr/sbin/networksetup';
  static const _system = '/usr/sbin/systemsetup';
  static const _defaults = '/usr/bin/defaults';

  MessageException _invalid(String key) =>
      MessageException(currentAppLocalizations.macEnvInvalid(key));

  Future<String> _run(
    String cmd,
    List<String> args, {
    String? input,
    bool checkOutput = true,
  }) async {
    final result = await runner(cmd, args, input: input);
    final output = result.stdout.toString().trim();
    if (result.exitCode != 0 ||
        (checkOutput &&
            RegExp(r'^\s*\*\* Error:', multiLine: true).hasMatch(output))) {
      final message = [
        result.stderr.toString().trim(),
        output,
      ].where((s) => s.isNotEmpty).join('\n');
      throw MessageException(
        message.isEmpty
            ? currentAppLocalizations.macEnvInvalid(p.basename(cmd))
            : message,
      );
    }
    return output;
  }

  static String _quote(String arg) => "'${arg.replaceAll("'", "'\\''")}'";

  Future<String> _admin(List<List<String>> commands, {bool capture = false}) {
    if (readOnly) throw MessageException(currentAppLocalizations.safeMode);
    var shell = commands.map((args) => args.map(_quote).join(' ')).join(' && ');
    if (capture) {
      const query =
          r'$(/usr/sbin/systemsetup -getusingnetworktime 2>/dev/null)';
      shell =
          'echo "BEFORE_NET=$query"; $shell; status=\$?; '
          'echo "AFTER_NET=$query"; echo "BATCH_STATUS=\$status"';
    }
    return _run('/usr/bin/osascript', [
      '-e',
      'do shell script ${jsonEncode('export LC_ALL=C LANG=C; $shell')} with administrator privileges',
    ], checkOutput: !capture);
  }

  @override
  Future<List<String>> listNetworkServices() async {
    final text = await _run(_ns, ['-listallnetworkservices']);
    return const LineSplitter()
        .convert(text)
        .map((line) => line.trim())
        .skip(1)
        .where((s) => s.isNotEmpty && !s.startsWith('*'))
        .toList();
  }

  Future<String> _service(String key) async {
    final name = key.substring(4);
    if (!(await listNetworkServices()).contains(name)) throw _invalid(key);
    return name;
  }

  File _preferences(String profile) {
    if (!validChromeProfile(profile)) throw _invalid(profile);
    final root = Directory(chromeDir).resolveSymbolicLinksSync();
    final file = File(p.join(root, profile, 'Preferences'));
    if (file.resolveSymbolicLinksSync() != file.path) throw _invalid(profile);
    return file;
  }

  @override
  List<String> listChromeProfiles() {
    final root = Directory(chromeDir);
    if (!root.existsSync()) return [];
    return [
      for (final dir
          in root.listSync(followLinks: false).whereType<Directory>())
        if (validChromeProfile(p.basename(dir.path)) &&
            FileSystemEntity.typeSync(
                  p.join(dir.path, 'Preferences'),
                  followLinks: false,
                ) ==
                FileSystemEntityType.file)
          p.basename(dir.path),
    ]..sort();
  }

  @override
  Future<void> preflight(List<String> keys) async {
    if (readOnly) throw MessageException(currentAppLocalizations.safeMode);
    for (final key in keys.where((k) => k.startsWith('chrome:'))) {
      if (await FileSystemEntity.type(
            p.join(chromeDir, 'SingletonLock'),
            followLinks: false,
          ) !=
          FileSystemEntityType.notFound) {
        throw MessageException(currentAppLocalizations.macEnvQuitChrome);
      }
      _preferences(key.substring(7));
    }
  }

  Future<Object?> _pref(String domain, String name) async {
    String raw;
    try {
      raw = await _run(_defaults, ['read', domain, name]);
    } on MessageException catch (error) {
      if (error.message.toLowerCase().contains('does not exist')) return null;
      rethrow;
    }
    if (name == 'Active') {
      return switch (raw.toLowerCase()) {
        '1' || 'true' || 'yes' => true,
        '0' || 'false' || 'no' => false,
        _ => throw _invalid(name),
      };
    }
    if (name == 'AppleLanguages' || name == 'ForcedLanguages') {
      final values = jsonDecode(
        await _run('/usr/bin/plutil', [
          '-convert',
          'json',
          '-o',
          '-',
          '--',
          '-',
        ], input: raw),
      );
      if (values is! List || !values.every((v) => v is String)) {
        throw _invalid(name);
      }
      return values.cast<String>();
    }
    return raw;
  }

  @override
  Future<Object?> read(String key) async {
    switch (key) {
      case 'timezone':
        final link = await Link(localtime).target();
        return RegExp(
              r'/zoneinfo(?:\.default)?/(.+)$',
            ).firstMatch(link)?.group(1) ??
            (throw _invalid(key));
      case 'autoTimezone':
        return _pref(_auto, 'Active');
      case 'languages':
        return _pref('-g', 'AppleLanguages');
      case 'chromePolicy':
        return _pref('com.google.Chrome', 'ForcedLanguages');
      case 'locale':
        return _pref('-g', 'AppleLocale');
      case 'networkTime':
        final raw = await _admin([
          [_system, '-getusingnetworktime'],
        ]);
        return _networkTime(raw) ?? (throw _invalid(key));
    }
    if (key.startsWith('dns:')) {
      final raw = await _run(_ns, ['-getdnsservers', await _service(key)]);
      if (raw.startsWith("There aren't any DNS Servers set on ")) {
        return <String>[];
      }
      if (raw.isEmpty) throw _invalid(key);
      return parseDnsIpList(raw);
    }
    if (key.startsWith('chrome:')) {
      final doc =
          jsonDecode(await _preferences(key.substring(7)).readAsString())
              as Map;
      return doc['intl']?['selected_languages'] as String?;
    }
    throw _invalid(key);
  }

  @override
  Future<bool> hasTimezone(String timezone) async =>
      validTimezone(timezone) &&
      await File(p.join(zoneinfoDir, timezone)).exists();

  Future<List<String>?> _adminArgs(String key, Object? value) async {
    switch (key) {
      case 'autoTimezone':
        if (value == null) return [_defaults, 'delete', _auto, 'Active'];
        if (value is! bool) throw _invalid(key);
        return [_defaults, 'write', _auto, 'Active', '-bool', value.toString()];
      case 'networkTime':
        if (value is! bool) throw _invalid(key);
        return [_system, '-setusingnetworktime', value ? 'on' : 'off'];
      case 'timezone':
        if (value is! String || !await hasTimezone(value)) {
          throw _invalid(key);
        }
        return [_system, '-settimezone', value];
    }
    if (!key.startsWith('dns:')) return null;
    final name = await _service(key);
    if (value is! List ||
        value.any((s) => s is! String || InternetAddress.tryParse(s) == null)) {
      throw _invalid(key);
    }
    final ips = parseDnsIpList(value.join(' '));
    return [
      _ns,
      '-setdnsservers',
      name,
      ...(ips.isEmpty ? ['Empty'] : ips),
    ];
  }

  Future<void> _writeUser(String key, Object? value) async {
    if (key == 'chromePolicy') {
      const domain = 'com.google.Chrome';
      const name = 'ForcedLanguages';
      if (value == null || (value is List && value.isEmpty)) {
        try {
          await _run(_defaults, ['delete', domain, name]);
        } on MessageException catch (error) {
          if (!error.message.toLowerCase().contains('does not exist')) rethrow;
        }
      } else {
        final tag = RegExp(r'^[A-Za-z]{2,3}(?:-[A-Za-z0-9]{2,8}){0,3}$');
        if (value is! List ||
            value.any((item) => item is! String || !tag.hasMatch(item))) {
          throw _invalid(key);
        }
        await _run(_defaults, [
          'write',
          domain,
          name,
          '-array',
          ...value.cast<String>(),
        ]);
      }
      return;
    }
    if (key == 'languages' || key == 'locale') {
      final name = key == 'languages' ? 'AppleLanguages' : 'AppleLocale';
      final args = switch (value) {
        null => ['delete', '-g', name],
        List() when key == 'languages' => [
          'write',
          '-g',
          name,
          '-array',
          ...value.cast<String>(),
        ],
        String() when key == 'locale' => [
          'write',
          '-g',
          name,
          '-string',
          value,
        ],
        _ => throw _invalid(key),
      };
      await _run(_defaults, args);
      return;
    }
    if (!key.startsWith('chrome:') || (value != null && value is! String)) {
      throw _invalid(key);
    }
    await preflight([key]);
    final file = _preferences(key.substring(7));
    final doc = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    if (value == null) {
      (doc['intl'] as Map?)?.remove('selected_languages');
    } else {
      (doc['intl'] ??= <String, dynamic>{})['selected_languages'] = value;
    }
    await writeEnvironmentJson(file, doc);
  }

  @override
  Future<void> write(String key, Object? value) async {
    try {
      await writeMany({key: value});
    } on MacWriteFailure catch (error, stack) {
      Error.throwWithStackTrace(error.cause, stack);
    }
  }

  @override
  Future<void> writeMany(Map<String, Object?> values) async {
    await writeManyAndCapture(values);
  }

  static bool? _networkTime(String raw, [String prefix = '']) {
    final match = RegExp(
      '${prefix}Network Time\\s*:\\s*(On|Off)\\b',
      caseSensitive: false,
    ).firstMatch(raw);
    return match == null ? null : match[1]!.toLowerCase() == 'on';
  }

  @override
  Future<Map<String, Object?>> writeManyAndCapture(
    Map<String, Object?> values,
  ) async {
    final batch = <String, List<String>>{};
    final attempted = <String>[];
    final captured = <String, Object?>{};
    Future<void> flush() async {
      if (batch.isEmpty) return;
      attempted.addAll(batch.keys);
      final capture = batch.containsKey('networkTime');
      final commands = <List<String>>[];
      String? timezone;
      for (final entry in batch.entries) {
        if (entry.key == 'autoTimezone' && timezone != null) {
          commands.add([
            '/bin/sh',
            '-c',
            r'case "$(/usr/bin/readlink "$1")" in */zoneinfo/"$2"|*/zoneinfo.default/"$2") exit 0;; *) exit 1;; esac',
            'verify-timezone',
            localtime,
            timezone,
          ]);
        }
        commands.add(entry.value);
        if (entry.key == 'timezone') timezone = entry.value.last;
      }
      final output = await _admin(commands, capture: capture);
      if (capture) {
        captured['networkTime'] = _networkTime(output, 'BEFORE_NET=') ?? true;
        if (!output.endsWith('BATCH_STATUS=0') ||
            output.contains('** Error:') ||
            _networkTime(output, 'AFTER_NET=') != values['networkTime']) {
          throw MessageException(
            currentAppLocalizations.macEnvVerifyFailed('networkTime'),
          );
        }
      }
      batch.clear();
    }

    try {
      await preflight(values.keys.toList());
      for (final entry in values.entries) {
        final args = await _adminArgs(entry.key, entry.value);
        if (args != null) {
          batch[entry.key] = args;
        } else {
          await flush();
          attempted.add(entry.key);
          await _writeUser(entry.key, entry.value);
        }
      }
      await flush();
    } catch (error) {
      throw MacWriteFailure(error, attempted, captured);
    }
    return captured;
  }

  Future<Set<String>> _processNames() async => const LineSplitter()
      .convert(await _run('/bin/ps', ['-axo', 'comm=']))
      .map((line) => p.basename(line.trim()))
      .toSet();

  Future<List<String>> _detect(
    Map<String, String> labels, {
    bool lowercase = false,
  }) async {
    if (!isMacOS) return [];
    try {
      final names = await _processNames();
      final keys = lowercase
          ? names.map((name) => name.toLowerCase()).toSet()
          : names;
      return {
        for (final entry in labels.entries)
          if (keys.contains(entry.key)) entry.value,
      }.toList();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<List<String>> detectRunningAiApps() => _detect(const {
    'Claude': 'Claude',
    'claude': 'Claude Code',
    'ChatGPT': 'ChatGPT',
    'codex': 'Codex',
    'Cursor': 'Cursor',
    'Google Chrome': 'Google Chrome',
    'Arc': 'Arc',
    'Brave Browser': 'Brave Browser',
  });

  @override
  Future<List<String>> detectConflictProxyApps() => _detect(const {
    'clash verge': 'Clash Verge',
    'clash-verge': 'Clash Verge',
    'clash-verge-service': 'Clash Verge',
    'verge-mihomo': 'Clash Verge',
    'verge-mihomo-alpha': 'Clash Verge',
    'clashx': 'ClashX',
    'clashx pro': 'ClashX Pro',
    'easyai': 'easyAI',
    'easyai-engine': 'easyAI',
    'easyai-helper': 'easyAI',
    'mihomo': 'mihomo',
    'sing-box': 'sing-box',
    'stash': 'Stash',
    'surge': 'Surge',
    'v2ray': 'v2ray',
    'xray': 'xray',
  }, lowercase: true);

  @override
  Future<List<String>> terminateAiDesktopApps(List<String> apps) async {
    await preflight([]);
    final stopped = <String>[];
    if (!isMacOS) return stopped;
    for (final name in const ['Claude', 'ChatGPT'].where(apps.contains)) {
      try {
        await _run('/usr/bin/osascript', [
          '-e',
          'if application "$name" is running then tell application "$name" to quit',
        ]);
      } on Exception catch (_) {}
      if ((await _processNames()).contains(name)) {
        final result = await runner('/usr/bin/pkill', ['-x', name]);
        if (result.exitCode != 0 && result.exitCode != 1) {
          throw MessageException(result.stderr.toString());
        }
      }
      stopped.add(name);
    }
    return stopped;
  }

  @override
  Future<List<String>> servicesWithActiveSystemProxy(
    List<String> services,
  ) async {
    final active = <String>[];
    final enabled = RegExp(
      r'^Enabled:\s*Yes\b',
      multiLine: true,
      caseSensitive: false,
    );
    for (final service in services) {
      try {
        for (final flag in const [
          '-getwebproxy',
          '-getsecurewebproxy',
          '-getsocksfirewallproxy',
          '-getautoproxyurl',
        ]) {
          if (enabled.hasMatch(await _run(_ns, [flag, service]))) {
            active.add(service);
            break;
          }
        }
      } catch (_) {
        active.add(service);
      }
    }
    return active;
  }

  @override
  Future<void> clearSystemProxies(List<String> services) async {
    if (services.isEmpty) return;
    await preflight([]);
    final allowed = await listNetworkServices();
    for (final name in services) {
      if (!allowed.contains(name)) throw _invalid(name);
    }
    await _admin([
      for (final service in services.toSet())
        for (final flag in const [
          '-setwebproxystate',
          '-setsecurewebproxystate',
          '-setsocksfirewallproxystate',
          '-setautoproxystate',
        ])
          [_ns, flag, service, 'off'],
    ]);
  }

  @override
  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  }) async {
    final ips = parseDnsIpList(servers.join(' '));
    return Future.wait([
      _probe('', host),
      for (final server in ips) _probe(server, host),
    ]);
  }

  Future<DnsProbeResult> _probe(String server, String host) async {
    try {
      final raw = server.isEmpty
          ? await _run('/usr/bin/dscacheutil', [
              '-q',
              'host',
              '-a',
              'name',
              host,
            ])
          : await _run('/usr/bin/dig', [
              '+short',
              '+time=2',
              '+tries=1',
              '@$server',
              '-q',
              host,
              '-t',
              'A',
            ]);
      final answers = raw
          .split(RegExp(r'\s+'))
          .where((s) => InternetAddress.tryParse(s) != null)
          .toSet()
          .toList();
      if (answers.isEmpty) {
        throw MessageException(currentAppLocalizations.dnsServerFailure);
      }
      return DnsProbeResult(server, answers);
    } catch (error) {
      return DnsProbeResult(server, [], error: error.toString());
    }
  }
}

Future<void> writeEnvironmentJson(File file, Map<String, Object?> value) async {
  await file.parent.create(recursive: true);
  final temp = await file.parent.createTemp('.environment-');
  try {
    final stage = await File(p.join(temp.path, 'data')).create();
    final mode = await Process.run('/bin/chmod', ['600', stage.path]);
    if (mode.exitCode != 0) {
      throw FileSystemException(mode.stderr.toString(), stage.path);
    }
    await stage.writeAsString(jsonEncode(value), flush: true);
    await stage.rename(file.path);
  } finally {
    await temp.delete(recursive: true);
  }
}
