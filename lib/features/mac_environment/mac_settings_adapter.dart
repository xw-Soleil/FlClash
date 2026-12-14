import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_dns_path.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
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
    environment: {
      'LC_ALL': 'C',
      'LANG': 'C',
      // A personal .digrc can add servers or queries outside the probe.
      if (executable == '/usr/bin/dig') 'HOME': '/var/empty',
    },
  );
  final decoded = process.stdout.transform(utf8.decoder);
  final output = executable == '/usr/sbin/netstat'
      ? decoded
            .transform(const LineSplitter())
            .where(
              (line) =>
                  line.contains('LISTEN') ||
                  line.trimRight().endsWith('com.apple.net.utun_control'),
            )
            .join('\n')
      : decoded.join();
  final errors = process.stderr.transform(utf8.decoder).join();
  if (input != null) process.stdin.write(input);
  await process.stdin.close();
  final status = process.exitCode;
  final exitCode =
      const {
        '/usr/bin/dscacheutil',
        '/usr/bin/dig',
        '/bin/ps',
        '/usr/sbin/netstat',
        '/usr/sbin/scutil',
        '/sbin/route',
      }.contains(executable)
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

typedef DetachedRunner =
    Future<void> Function(String executable, List<String> args);

Future<void> startDetachedMacCommand(
  String executable,
  List<String> args,
) async {
  await Process.start(
    executable,
    args,
    environment: {'LC_ALL': 'C', 'LANG': 'C'},
    mode: ProcessStartMode.detached,
  );
}

class MacWriteFailure implements Exception {
  MacWriteFailure(this.cause, this.attempted);
  final Object cause;
  final List<String> attempted;
  @override
  String toString() => cause.toString();
}

abstract class MacSettingsAdapter {
  Future<List<String>?> managedChromeLanguages() async => null;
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

  /// Starts the privileged writes without waiting for them, for an exit that
  /// cannot stay open behind a password prompt.
  Future<void> writeManyDetached(Map<String, Object?> values) =>
      writeMany(values);

  Future<List<MacProcess>> detectAiProcesses();
  Future<List<String>> detectRunningAiApps() async =>
      (await detectAiProcesses()).map((m) => m.label).toSet().toList();
  Future<void> revealProcess(MacProcess process);
  Future<void> forceQuitProcess(MacProcess process);
  Future<MacProxyObservation> observeProxies();
  Future<List<String>> terminateAiDesktopApps(List<String> apps);

  /// Kills Claude desktop and Claude Code at once, without asking them to
  /// quit; returns which of the two were running.
  Future<List<String>> killClaudeApps() async => const [];
  Future<void> clearSystemProxies(List<String> services);
  Future<MacDnsPath> readDnsPath() async => const MacDnsPath();
  Future<DnsProbeResult?> probeTunDns(
    MacDnsPath path, {
    bool soa = false,
  }) async => null;
  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  });
}

const claudeDesktopLabel = 'Claude';
const claudeCodeLabel = 'Claude Code';

/// Claude desktop with its helpers, and Claude Code whether bundled with it,
/// installed on its own or run by node, by pid. [paths] is `ps -o pid=,comm=`,
/// one full executable path per line, and [commands] is `ps -o pid=,args=`.
Map<int, String> claudeProcesses(String paths, String commands, {int? except}) {
  final line = RegExp(r'^\s*(\d+)\s+(.+)$');
  final node = RegExp(r'^(\S*/)?node\s+\S*@anthropic-ai/claude-code/');
  final found = <int, String>{};
  for (final (text, byPath) in [(paths, true), (commands, false)]) {
    for (final entry in LineSplitter.split(text)) {
      final match = line.firstMatch(entry);
      if (match == null) continue;
      final pid = int.parse(match[1]!);
      final value = match[2]!.trim();
      if (pid == except || found.containsKey(pid)) continue;
      final label = !byPath
          ? node.hasMatch(value)
                ? claudeCodeLabel
                : null
          : value.contains('/Application Support/Claude/') ||
                value.contains('/.local/share/claude/') ||
                p.basename(value) == 'claude'
          ? claudeCodeLabel
          : value.contains('/Claude.app/Contents/')
          ? claudeDesktopLabel
          : null;
      if (label != null) found[pid] = label;
    }
  }
  return found;
}

class ProcessMacSettingsAdapter extends MacSettingsAdapter {
  ProcessMacSettingsAdapter({
    this.runner = runMacCommand,
    this.detach = startDetachedMacCommand,
    this.readManagedLanguages,
    this.applyWithService,
    String? chromeDir,
    this.zoneinfoDir = '/usr/share/zoneinfo',
    this.localtime = '/etc/localtime',
    bool? isMacOS,
    this.readOnly = false,
  }) : _chromeDir = chromeDir,
       isMacOS = isMacOS ?? Platform.isMacOS;

  final ProcessRunner runner;
  final DetachedRunner detach;
  final Future<List<String>?> Function()? readManagedLanguages;
  final Future<bool> Function(Map<String, Object?>)? applyWithService;

  @override
  Future<List<String>?> managedChromeLanguages() async =>
      isMacOS ? await readManagedLanguages?.call() : null;

  Future<bool> _tryService(Map<String, Object?> values) async =>
      !readOnly &&
      isMacOS &&
      applyWithService != null &&
      await applyWithService!(values);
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

  Future<String> _run(String cmd, List<String> args, {String? input}) async {
    final result = await runner(cmd, args, input: input);
    final output = result.stdout.toString().trim();
    if (result.exitCode != 0 ||
        RegExp(r'^\s*\*\* Error:', multiLine: true).hasMatch(output)) {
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

  static const _osascript = '/usr/bin/osascript';

  /// The password dialog is the one notice macOS shows for the change, so
  /// it names the zone the clock is about to move to.
  List<String> _adminScript(List<List<String>> commands, {String? timezone}) {
    final strings = currentAppLocalizations;
    if (readOnly) throw MessageException(strings.safeMode);
    final shell = commands
        .map((args) => args.map(_quote).join(' '))
        .join(' && ');
    final prompt = timezone == null
        ? strings.macEnvAdminPrompt
        : strings.macEnvAdminPromptTimezone(timezone);
    final script =
        'do shell script ${jsonEncode('export LC_ALL=C LANG=C; $shell')} '
        'with prompt ${jsonEncode(prompt)} '
        'with administrator privileges';
    return ['-e', script];
  }

  Future<String> _admin(List<List<String>> commands) async =>
      _run(_osascript, _adminScript(commands));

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
    if (keys.any((key) => key == 'chromePolicy' || key.startsWith('chrome:')) &&
        await managedChromeLanguages() != null) {
      throw MessageException(currentAppLocalizations.macEnvChromeManaged);
    }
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
      await preflight([key]);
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

  static const _flushDnsScript =
      '/usr/bin/dscacheutil -flushcache; '
      '/usr/bin/killall -HUP mDNSResponder; exit 0';
  static const _flushDnsCache = ['/bin/sh', '-c', _flushDnsScript];

  List<List<String>> _batchCommands(Map<String, List<String>> batch) {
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
    return [...commands, _flushDnsCache];
  }

  @override
  Future<void> writeManyDetached(Map<String, Object?> values) async {
    final batch = <String, List<String>>{};
    for (final entry in values.entries) {
      batch[entry.key] =
          await _adminArgs(entry.key, entry.value) ??
          (throw _invalid(entry.key));
    }
    if (batch.isEmpty) return;
    if (await _tryService(values)) return;
    await detach(
      _osascript,
      _adminScript(_batchCommands(batch), timezone: batch['timezone']?.last),
    );
  }

  @override
  Future<void> writeMany(Map<String, Object?> values) async {
    final batch = <String, List<String>>{};
    final attempted = <String>[];
    Future<void> flush() async {
      if (batch.isEmpty) return;
      attempted.addAll(batch.keys);
      if (await _tryService({for (final key in batch.keys) key: values[key]})) {
        batch.clear();
        return;
      }
      await _run(
        _osascript,
        _adminScript(_batchCommands(batch), timezone: batch['timezone']?.last),
      );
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
      throw MacWriteFailure(error, attempted);
    }
  }

  Future<Set<String>> _processNames() async => const LineSplitter()
      .convert(await _run('/bin/ps', ['-axo', 'comm=']))
      .map((line) => p.basename(line.trim()))
      .toSet();

  static const _clients = {
    ...aiAppLabels,
    'Safari': 'Safari',
    'firefox': 'Firefox',
    'Microsoft Edge': 'Microsoft Edge',
    'Google Chrome': 'Google Chrome',
    'Arc': 'Arc',
    'Brave Browser': 'Brave Browser',
  };

  Future<String> _processTable() =>
      _run('/bin/ps', ['-axww', '-o', processColumns]);

  List<MacProcess> _clientProcesses(String table) =>
      parseMacProcesses(table, _clients, resolveName: aiProcessName);

  @override
  Future<List<MacProcess>> detectAiProcesses() async {
    if (!isMacOS) return [];
    final table = await _processTable();
    if (table.isEmpty) throw _invalid('ps');
    final processes = _clientProcesses(table);
    final order = _clients.values.toList();
    processes.sort((a, b) {
      final byName = order.indexOf(a.label).compareTo(order.indexOf(b.label));
      return byName == 0 ? a.pid.compareTo(b.pid) : byName;
    });
    return processes;
  }

  @override
  Future<List<String>> detectRunningAiApps() async {
    try {
      return await super.detectRunningAiApps();
    } catch (_) {
      return [];
    }
  }

  @override
  Future<void> revealProcess(MacProcess process) async {
    if (!isMacOS || !p.posix.isAbsolute(process.path)) {
      throw _invalid(process.label);
    }
    await _run('/usr/bin/open', ['-R', process.bundle ?? process.path]);
  }

  @override
  Future<void> forceQuitProcess(MacProcess process) async {
    final strings = currentAppLocalizations;
    if (!isMacOS || readOnly || !process.canQuit || process.pid == pid) {
      throw MessageException(strings.macEnvProcessProtected);
    }
    Future<bool> stillRunning() async {
      final table = await _processTable();
      final exact = [
        ..._clientProcesses(table),
        ...proxyProcesses(table).where((m) => !m.label.startsWith('flclash')),
      ];
      return exact.contains(process);
    }

    if (!await stillRunning()) {
      throw MessageException(strings.macEnvProcessChanged);
    }
    await _run('/bin/kill', ['-KILL', process.pid.toString()]);
    for (var attempt = 0; attempt < 5; attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (!await stillRunning()) return;
    }
    throw MessageException(strings.macEnvQuitFailed);
  }

  @override
  Future<MacProxyObservation> observeProxies() async {
    if (!isMacOS) return const MacProxyObservation(available: false);
    Future<String?> read(String command, List<String> args) async {
      try {
        return await _run(command, args);
      } catch (_) {
        return null;
      }
    }

    final (processes, sockets, proxy) = await (
      read('/bin/ps', ['-axww', '-o', processColumns]),
      read('/usr/sbin/netstat', ['-anv']),
      read('/usr/sbin/scutil', ['--proxy']),
    ).wait;
    return parseMacProxyObservation(
      processes: processes ?? '',
      sockets: sockets,
      systemProxy: proxy,
    );
  }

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
  Future<List<String>> killClaudeApps() async {
    if (!isMacOS) return const [];
    final (paths, commands) = await (
      _run('/bin/ps', ['-axww', '-o', 'pid=,comm=']),
      _run('/bin/ps', ['-axww', '-o', 'pid=,args=']),
    ).wait;
    final found = claudeProcesses(paths, commands, except: pid);
    if (found.isEmpty) return const [];
    await runner('/bin/kill', ['-9', for (final id in found.keys) '$id']);
    return {...found.values}.toList();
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

  Future<String?> _dnsDevice(String server) async {
    try {
      final text = await _run('/sbin/route', [
        '-n',
        'get',
        if (server.contains(':')) '-inet6',
        server,
      ]);
      return RegExp(
        r'^\s*interface:\s*(\w+)',
        multiLine: true,
      ).firstMatch(text)?[1];
    } catch (_) {
      return null;
    }
  }

  @override
  Future<MacDnsPath> readDnsPath() async {
    if (!isMacOS) return const MacDnsPath();
    final plan = parseMacDnsPlan(await _run('/usr/sbin/scutil', ['--dns']));
    final routes = await Future.wait(
      plan.servers.map(
        (server) async => MapEntry(server, await _dnsDevice(server)),
      ),
    );
    return MacDnsPath(
      plan: plan,
      routes: Map.unmodifiable(Map.fromEntries(routes)),
    );
  }

  @override
  Future<DnsProbeResult?> probeTunDns(
    MacDnsPath path, {
    bool soa = false,
  }) async {
    final server = path.probeServer;
    if (!isMacOS || readOnly || server == null) return null;
    if (await _dnsDevice(server) != path.core!.device) return null;
    return _probe(server, macDnsProbeHost, soa: soa);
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

  Future<DnsProbeResult> _probe(
    String server,
    String host, {
    bool soa = false,
  }) async {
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
              soa ? 'SOA' : 'A',
            ]);
      final answers = soa
          ? [if (raw.isNotEmpty) raw]
          : raw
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
