import 'dart:io';

import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/models/clash_config.dart';

enum EnterpriseDnsIssue { domain, protectedDomain, server, interface, conflict }

final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _interface = RegExp(
  r'^(?:en|utun|ppp|ipsec|bridge|vlan|tun|tap)\d{1,5}$',
);

bool _privateServer(String server) {
  final address = InternetAddress.tryParse(server);
  if (address == null ||
      address.type != InternetAddressType.IPv4 ||
      address.address != server) {
    return false;
  }
  final octets = address.rawAddress;
  return switch (octets[0]) {
    10 => true,
    172 => octets[1] >= 16 && octets[1] <= 31,
    192 => octets[1] == 168,
    100 => octets[1] >= 64 && octets[1] <= 127,
    _ => false,
  };
}

bool _internalDomain(String value) {
  if (value.length > 253 || !value.contains('.')) return false;
  final parts = value.split('.');
  return parts.every(_label.hasMatch) && int.tryParse(parts.last) == null;
}

bool enterpriseInterface(String name) => _interface.hasMatch(name);

EnterpriseDnsIssue? enterpriseDnsIssue(
  EnterpriseDns config, {
  Set<String> outbounds = const {},
}) {
  if (config.domains.isEmpty || !config.domains.every(_internalDomain)) {
    return EnterpriseDnsIssue.domain;
  }
  if (config.domains.any(coversAiDomain)) {
    return EnterpriseDnsIssue.protectedDomain;
  }
  if (config.servers.isEmpty || !config.servers.every(_privateServer)) {
    return EnterpriseDnsIssue.server;
  }
  if (!enterpriseInterface(config.interfaceName)) {
    return EnterpriseDnsIssue.interface;
  }
  if (outbounds.contains(config.interfaceName)) {
    return EnterpriseDnsIssue.conflict;
  }
  return null;
}

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

String _domainProvider(
  Map<String, dynamic> providers,
  String base,
  List<String> payload,
) {
  var name = base;
  for (var suffix = 2; providers.containsKey(name); suffix++) {
    name = '$base-$suffix';
  }
  providers[name] = {
    'type': 'inline',
    'behavior': 'domain',
    'payload': payload,
  };
  return name;
}

List<String> _whitelistRules(
  List<String> patterns,
  Map<String, dynamic> providers,
) {
  final domains = <String>[];
  final rules = <String>[];
  for (final pattern in patterns) {
    final separator = pattern.indexOf(':');
    final type = separator < 0
        ? ''
        : pattern.substring(0, separator).toUpperCase();
    if (type == 'RULE-SET' || type == 'GEOSITE') {
      for (final name in pattern.substring(separator + 1).split(',')) {
        rules.add('$type,$name,fake-ip');
      }
    } else {
      domains.add(pattern);
    }
  }
  if (domains.isNotEmpty) {
    final name = _domainProvider(providers, 'flclash-fake-ip', domains);
    rules.add('RULE-SET,$name,fake-ip');
  }
  return [...rules, 'MATCH,real-ip'];
}

String? applyEnterpriseDns(
  Map rawConfig,
  EnterpriseDns config, {
  required Set<String> outbounds,
}) {
  if (!config.enabled) return null;
  final issue = enterpriseDnsIssue(config, outbounds: outbounds);
  final domains = config.domains
      .where(_internalDomain)
      .where((name) => !coversAiDomain(name))
      .map((name) => '+.$name')
      .toList();
  if (domains.isEmpty) return null;

  // Consecutive literal DNS policies share a trie, where a subscription's
  // more specific name would win. An inline rule set is a separate matcher.
  final providers = _map(rawConfig['rule-providers']);
  final name = _domainProvider(providers, 'flclash-enterprise', domains);
  final dns = _map(rawConfig['dns']);
  final servers = issue != null
      ? ['rcode://refused']
      : [for (final ip in config.servers) 'udp://$ip#${config.interfaceName}'];
  if (issue == null) {
    // mihomo checks hosts even for a literal resolver IP before dialing it.
    rawConfig['hosts'] = {
      ..._map(rawConfig['hosts']),
      for (final ip in config.servers) ip: ip,
    };
  }
  dns['enable'] = true;
  void prependPolicy(String key) {
    final policies = _map(dns[key]);
    policies.remove('rule-set:$name');
    dns[key] = {'rule-set:$name': servers, ...policies};
  }

  prependPolicy('nameserver-policy');
  if (dns['proxy-server-nameserver'] case final List values
      when values.isNotEmpty) {
    prependPolicy('proxy-server-nameserver-policy');
  }
  if (dns['direct-nameserver'] case final List values when values.isNotEmpty) {
    dns['direct-nameserver-follow-policy'] = true;
  }

  if (dns['enhanced-mode'] == 'fake-ip') {
    final filter = switch (dns['fake-ip-filter']) {
      final List items => items.whereType<String>().toList(),
      _ => <String>[],
    };
    final mode = dns['fake-ip-filter-mode'];
    if (mode == 'rule' || mode == 'whitelist') {
      dns['fake-ip-filter-mode'] = 'rule';
      dns['fake-ip-filter'] = [
        'RULE-SET,$name,real-ip',
        ...mode == 'rule' ? filter : _whitelistRules(filter, providers),
      ];
    } else {
      dns['fake-ip-filter'] = [...filter, ...domains];
    }
  }
  rawConfig['rule-providers'] = providers;
  rawConfig['dns'] = dns;
  return 'RULE-SET,$name,${issue == null ? 'DIRECT' : 'REJECT'}';
}
