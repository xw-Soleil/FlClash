import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/l10n/l10n.dart';

import 'mac_process.dart';

class MacProxyObservation {
  const MacProxyObservation({
    this.processes = const [],
    this.helpers = const [],
    this.possible = const [],
    this.confirmed = const [],
    this.available = true,
  });

  final List<MacProcess> processes;
  final List<String> helpers;
  final List<String> possible;
  final List<String> confirmed;
  final bool available;

  List<String> get conflicts => {...confirmed, ...possible}.toList();

  String summary(AppLocalizations strings) {
    if (confirmed.isNotEmpty) {
      return strings.macEnvProxyOwner(confirmed.join(', '));
    }
    if (possible.isNotEmpty) {
      return strings.macEnvConflictsDesc(possible.join(', '));
    }
    if (!available) return strings.macEnvProxyUnverified;
    return strings.macEnvProxyClear;
  }

  String? detail(AppLocalizations strings) {
    final lines = [
      if (confirmed.isNotEmpty && possible.isNotEmpty)
        strings.macEnvConflictsDesc(possible.join(', ')),
      if (!available && conflicts.isNotEmpty) strings.macEnvProxyUnverified,
      if (helpers.isNotEmpty) strings.macEnvProxyHelpers(helpers.join(', ')),
    ];
    return lines.isEmpty ? null : lines.join('\n');
  }
}

const _apps = {
  'clash verge': 'Clash Verge',
  'clash-verge': 'Clash Verge',
  'clash-verge-service': 'Clash Verge',
  'clash-core-service': 'Clash',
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
};

const _helpers = {'clash-verge-service', 'clash-core-service', 'easyai-helper'};
final _own = {...guardProcessNames, 'flclashcore'};

List<MacProcess> proxyProcesses(String output) => parseMacProcesses(
  output,
  {..._apps, for (final name in _own) name: name},
  helpers: _helpers,
  ignoreCase: true,
);

typedef _Endpoint = ({String host, int port});

// scutil nests per-interface overrides under __SCOPED__. Only the top-level
// settings identify the default system proxy.
Map<String, String>? _proxySettings(String? text) {
  if (text == null) return null;
  final values = <String, String>{};
  var depth = 0;
  var dictionary = false;
  for (final raw in LineSplitter.split(text)) {
    final line = raw.trim();
    if (line.endsWith('{')) {
      if (depth == 0) dictionary = line == '<dictionary> {';
      depth++;
    } else if (line == '}') {
      if (--depth < 0) return null;
    } else if (depth <= 1) {
      final index = line.indexOf(':');
      if (index < 1) continue;
      values[line.substring(0, index).trim()] = line
          .substring(index + 1)
          .trim();
    }
  }
  const flags = {
    'HTTPEnable',
    'HTTPSEnable',
    'SOCKSEnable',
    'ProxyAutoConfigEnable',
    'ProxyAutoDiscoveryEnable',
  };
  if (depth != 0 || (!dictionary && !values.keys.any(flags.contains))) {
    return null;
  }
  for (final flag in flags) {
    if (!const {null, '0', '1'}.contains(values[flag])) return null;
  }
  return values;
}

String? _localHost(String? name) {
  if (name == null) return null;
  if (name.toLowerCase() == 'localhost') return 'localhost';
  final address = InternetAddress.tryParse(
    name.startsWith('[') && name.endsWith(']')
        ? name.substring(1, name.length - 1)
        : name,
  );
  return address != null && address.isLoopback ? address.address : null;
}

bool _matches(String bind, String proto, String host) {
  if (bind == '*' || bind == '0.0.0.0' || bind == '::') {
    return host == 'localhost' ||
        proto.contains(host.contains(':') ? '6' : '4');
  }
  final local = _localHost(bind);
  if (host == 'localhost') return local == '127.0.0.1' || local == '::1';
  return local == host;
}

MacProxyObservation parseMacProxyObservation({
  required String processes,
  String? sockets,
  String? systemProxy,
}) {
  final owners = <int, String>{};
  final helpers = <String>{};
  final possible = <String>{};
  final confirmed = <String>{};
  final observed = proxyProcesses(processes);
  final hasPids = RegExp(
    r'^\s*[1-9]\d*\s+',
    multiLine: true,
  ).hasMatch(processes);
  for (final entry in observed) {
    final name = entry.path.split('/').last.toLowerCase();
    if (entry.pid > 0) owners[entry.pid] = name;
    if (_own.contains(name)) continue;
    (entry.helper ? helpers : possible).add(entry.label);
  }

  final settings = _proxySettings(systemProxy);
  final automatic =
      settings?['ProxyAutoConfigEnable'] == '1' ||
      settings?['ProxyAutoDiscoveryEnable'] == '1';
  var available = hasPids && settings != null && !automatic;
  final targets = <_Endpoint, Set<String?>>{};
  for (final scheme in const ['HTTP', 'HTTPS', 'SOCKS']) {
    if (settings?['${scheme}Enable'] != '1') continue;
    final port = int.tryParse(settings?['${scheme}Port'] ?? '');
    final host = _localHost(settings?['${scheme}Proxy']);
    if (host == null || port == null || port < 1 || port > 65535) {
      available = false;
      continue;
    }
    targets[(host: host, port: port)] = {};
  }

  final spaces = RegExp(r'\s+');
  var parsedSockets = false;
  for (final line in LineSplitter.split(sockets ?? '')) {
    // Darwin netstat -anv puts pid in column 8 for kctl and 11 for TCP.
    if (line.contains('com.apple.net.utun_control')) {
      final fields = line.trim().split(spaces);
      if (fields.length <= 8 ||
          fields.first != 'kctl' ||
          fields.last != 'com.apple.net.utun_control') {
        continue;
      }
      final pid = int.tryParse(fields[7]);
      if (pid == null) continue;
      final app = _apps[owners[pid]];
      if (app != null) possible.add(app);
      parsedSockets = true;
      continue;
    }
    if (!line.contains('LISTEN')) continue;
    final fields = line.trim().split(spaces);
    if (fields.length <= 10 ||
        !const {'tcp4', 'tcp6', 'tcp46'}.contains(fields.first) ||
        fields[5] != 'LISTEN') {
      continue;
    }
    final local = fields[3];
    final dot = local.lastIndexOf('.');
    if (dot <= 0) continue;
    final port = int.tryParse(local.substring(dot + 1));
    if (port == null) continue;
    parsedSockets = true;
    for (final entry in targets.entries) {
      if (port != entry.key.port ||
          !_matches(local.substring(0, dot), fields.first, entry.key.host)) {
        continue;
      }
      entry.value.add(owners[int.tryParse(fields[10])]);
    }
  }

  for (final matches in targets.values) {
    final app = matches.length == 1 ? _apps[matches.single] : null;
    if (app != null && !automatic) {
      confirmed.add(app);
    } else if (matches.length != 1 || !_own.contains(matches.single)) {
      available = false;
      possible.addAll(matches.map((name) => _apps[name]).whereType<String>());
    }
  }

  List<String> ordered(Set<String> labels) =>
      _apps.values.toSet().where(labels.contains).toList();
  possible.removeAll(confirmed);
  helpers.removeAll({...possible, ...confirmed});
  return MacProxyObservation(
    processes: observed.where((m) => !_own.contains(m.label)).toList(),
    helpers: ordered(helpers),
    possible: ordered(possible),
    confirmed: ordered(confirmed),
    available: available && parsedSockets,
  );
}
