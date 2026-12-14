import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/core/interface.dart';

class MacDnsPath {
  const MacDnsPath({this.core, this.routes = const {}, this.plan});

  final CoreNetworkSnapshot? core;
  final Map<String, String?> routes;
  final MacDnsPlan? plan;

  bool get uncertain {
    if (routes.isEmpty || routes.containsValue(null)) return true;
    final config = plan;
    return config != null &&
        (!config._complete ||
            routes.length != config.servers.length ||
            !config.servers.containsAll(routes.keys) ||
            config._resolvers.any(
              (r) =>
                  r.device != null &&
                  r.servers.any((server) => routes[server] != r.device),
            ));
  }

  /// Verifies preferred routes only. A lookup may still retry or bypass them.
  bool get verified {
    final active = core;
    if (active == null ||
        !active.tun ||
        !_tunnel.hasMatch(active.device) ||
        uncertain) {
      return false;
    }
    final preferred = plan?._preferred;
    return routes.entries.every((route) {
      if (active.resolvers.contains(route.key)) {
        return route.value == active.device;
      }
      return preferred != null &&
          !preferred.contains(route.key) &&
          _physical.hasMatch(route.value!);
    });
  }

  bool get hasSecondary =>
      verified && routes.values.any((d) => d != core!.device);

  String? get probeServer {
    final active = core;
    if (active == null || !verified) return null;
    for (final server in plan?._probeServers ?? routes.keys) {
      if (routes[server] == active.device &&
          active.resolvers.contains(server) &&
          InternetAddress.tryParse(server)?.type == InternetAddressType.IPv4) {
        return server;
      }
    }
    return null;
  }

  String get detail {
    String path(String ip) => '$ip → ${routes[ip] ?? "?"}';
    final config = plan;
    if (config == null || config.servers.isEmpty) {
      return routes.keys.map(path).join(', ');
    }
    return config._resolvers
        .map((r) {
          final scope = _scopeLabel(r.suffix);
          final devices = r.servers.map((ip) => routes[ip]).toSet();
          final line = devices.length == 1 && r.servers.length > 1
              ? '${r.servers.join(", ")} → ${devices.single ?? "?"}'
              : r.servers.map(path).join(', ');
          return '$scope$line (order=${r.order ?? "?"})';
        })
        .join('\n');
  }
}

final _physical = RegExp(r'^en\d+$');
final _tunnel = RegExp(r'^utun\d+$');

typedef _Resolver = ({
  String suffix,
  Set<String> servers,
  String? device,
  int? order,
  bool reachable,
  Set<String> types,
});

class MacDnsPlan {
  const MacDnsPlan._(
    this.servers,
    this._preferred,
    this._probeServers,
    this._resolvers,
    this._complete,
  );

  final Set<String> servers;
  final Set<String> _preferred;
  final Set<String> _probeServers;
  final List<_Resolver> _resolvers;
  final bool _complete;
}

const macDnsProbeHost = 'example.com';
const _targets = [...aiGuardDomains, ...aiGuardExactHosts, macDnsProbeHost];

String _scopeLabel(String suffix) {
  if (suffix.isEmpty) return '';
  for (final host in _targets) {
    if (suffix.endsWith('.$host')) return '*.$host · ';
  }
  return '$suffix · ';
}

bool _matches(String host, String suffix) =>
    host == suffix || host.endsWith('.$suffix');

Set<String> macDnsResolvers(String output) => parseMacDnsPlan(output).servers;

Map<String, String> _fields(String block) {
  final fields = <String, String>{};
  for (final line in block.split('\n')) {
    final split = line.indexOf(':');
    if (split < 0) continue;
    fields[line.substring(0, split).trim()] = line.substring(split + 1).trim();
  }
  return fields;
}

bool _reachable(String? value) {
  const reachable = 1 << 1;
  const connectionRequired = 1 << 2;
  const interventionRequired = 1 << 4;
  final flags = int.tryParse(value?.split(' ').first ?? '') ?? 0;
  return flags & (reachable | connectionRequired | interventionRequired) ==
      reachable;
}

MacDnsPlan parseMacDnsPlan(String output) {
  // Interface- and service-bound queries have separate resolver lists.
  final unscoped = output.split('DNS configuration (for ').first;
  final blocks = unscoped.split(
    RegExp(r'^[ \t]*resolver #\d+', multiLine: true),
  );
  final groups = <String, List<_Resolver>>{};
  final servers = <String>{};
  var complete = true;
  for (final block in blocks.skip(1)) {
    final fields = _fields(block);
    final flags = fields['flags'] ?? '';
    if (flags.contains('Scoped') || flags.contains('Service-specific')) {
      continue;
    }
    final suffix = (fields['domain'] ?? '').toLowerCase().replaceAll(
      RegExp(r'^\.|\.$'),
      '',
    );
    if (suffix.isNotEmpty &&
        !_targets.any(
          (host) =>
              _matches(host, suffix) ||
              (!aiGuardExactHosts.contains(host) && _matches(suffix, host)),
        )) {
      continue;
    }
    final addresses = <String>{};
    for (final field in fields.entries) {
      if (!field.key.startsWith('nameserver[')) continue;
      final ip = InternetAddress.tryParse(field.value);
      if (ip == null) {
        complete = false;
      } else {
        addresses.add(ip.address);
      }
    }
    if (addresses.isEmpty || (fields['port'] ?? '53') != '53') complete = false;
    servers.addAll(addresses);
    final index = fields['if_index'];
    final device = index == null
        ? null
        : RegExp(r'\((\w+)\)').firstMatch(index)?[1];
    if (index != null && device == null) complete = false;
    (groups[suffix] ??= []).add((
      suffix: suffix,
      servers: addresses,
      device: device,
      order: int.tryParse(fields['order'] ?? ''),
      reachable: _reachable(fields['reach']),
      types: {
        if (flags.contains('Request A records')) 'A',
        if (flags.contains('Request AAAA records')) 'AAAA',
      },
    ));
  }

  if (servers.length > 12 ||
      !(groups['']?.any((r) => r.servers.isNotEmpty) ?? false)) {
    return const MacDnsPlan._({}, {}, {}, [], false);
  }
  return _prioritize(groups, servers, complete);
}

MacDnsPlan _prioritize(
  Map<String, List<_Resolver>> groups,
  Set<String> servers,
  bool complete,
) {
  // resolver(5) selects the longest suffix before comparing search orders.
  final scopes = {''};
  var probeScope = '';
  for (final host in _targets) {
    var best = '';
    for (final suffix in groups.keys) {
      if (_matches(suffix, host)) scopes.add(suffix);
      if (_matches(host, suffix) && suffix.length > best.length) best = suffix;
    }
    if (host == macDnsProbeHost) probeScope = best;
    scopes.add(best);
  }
  final preferred = <String>{};
  final probeServers = <String>{};
  for (final suffix in scopes) {
    final peers = groups[suffix]!;
    peers.sort((a, b) => (a.order ?? 0).compareTo(b.order ?? 0));
    if (peers.length > 1 && peers.any((r) => (r.order ?? 0) <= 0)) {
      complete = false;
    }
    final top = peers.where((r) => r.order == peers.first.order);
    final types = top.expand((r) => r.types).toSet();
    if (top.any((r) => !r.reachable) ||
        peers.any((r) => r.types.isEmpty || !types.containsAll(r.types))) {
      complete = false;
    }
    preferred.addAll(top.expand((r) => r.servers));
    if (suffix == probeScope) {
      probeServers.addAll(
        top.where((r) => r.types.contains('A')).expand((r) => r.servers),
      );
    }
  }
  return MacDnsPlan._(
    Set.unmodifiable(servers),
    preferred,
    probeServers,
    groups.values.expand((g) => g).toList(),
    complete,
  );
}
