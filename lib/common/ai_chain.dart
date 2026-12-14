import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:flutter/foundation.dart';

const aiChainMaxFronts = 8;

bool _safeLabel(String name) =>
    name.trim().isNotEmpty &&
    !name.contains('://') &&
    !name.contains(RegExp(r'[\x00-\x1f\x7f]'));

@immutable
class AiChainRef {
  const AiChainRef({
    required this.profileId,
    required this.name,
    required this.fingerprint,
  });

  static const _invalid = AiChainRef(profileId: 0, name: '', fingerprint: '');
  static final _digest = RegExp(r'^[a-f0-9]{64}$');

  final int profileId;
  final String name;
  final String fingerprint;

  bool get isValid =>
      profileId > 0 && _safeLabel(name) && _digest.hasMatch(fingerprint);

  factory AiChainRef.fromJson(Object? json) => switch (json) {
    {
      'profileId': final int id,
      'name': final String name,
      'fingerprint': final String fingerprint,
    } =>
      AiChainRef(profileId: id, name: name, fingerprint: fingerprint),
    _ => _invalid,
  };

  Map<String, Object> toJson() => {
    'profileId': profileId,
    'name': name,
    'fingerprint': fingerprint,
  };

  @override
  bool operator ==(Object other) =>
      other is AiChainRef &&
      profileId == other.profileId &&
      name == other.name &&
      fingerprint == other.fingerprint;

  @override
  int get hashCode => Object.hash(profileId, name, fingerprint);
}

@immutable
class AiChain {
  AiChain({required List<AiChainRef> fronts, required this.exit})
    : fronts = List.unmodifiable(fronts);

  const AiChain.invalid() : fronts = const [], exit = AiChainRef._invalid;

  final List<AiChainRef> fronts;
  final AiChainRef exit;

  String get id => md5.convert(utf8.encode(jsonEncode(toJson()))).toString();

  Set<int> get profileIds => {
    exit.profileId,
    for (final ref in fronts) ref.profileId,
  };

  bool get isValid =>
      fronts.isNotEmpty &&
      fronts.length <= aiChainMaxFronts &&
      exit.isValid &&
      fronts.every((ref) => ref.isValid) &&
      {...fronts, exit}.length == fronts.length + 1;

  factory AiChain.fromJson(Object? json) {
    if (json case {
      'fronts': final List fronts,
      'exit': final Object exit,
    } when fronts.length <= aiChainMaxFronts) {
      final chain = AiChain(
        fronts: fronts.map(AiChainRef.fromJson).toList(),
        exit: AiChainRef.fromJson(exit),
      );
      if (chain.isValid) return chain;
    }
    return const AiChain.invalid();
  }

  Map<String, Object> toJson() => {
    'fronts': [for (final ref in fronts) ref.toJson()],
    'exit': exit.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is AiChain &&
      exit == other.exit &&
      listEquals(fronts, other.fronts);

  @override
  int get hashCode => Object.hash(exit, Object.hashAll(fronts));
}

@immutable
class AiChainNode {
  const AiChainNode({
    required this.ref,
    required this.profileLabel,
    required this.type,
  });

  final AiChainRef ref;
  final String profileLabel;
  final String type;
}

class AiChainSetup {
  const AiChainSetup(this.id, this.route);

  final String id;
  final AiChainRoute? route;

  Map<String, dynamic> toWire() => {'id': id, ...?route?.toJson()};
}

class AiChainRoute {
  const AiChainRoute._(this.fronts, this.exit);

  final List<Map<String, dynamic>> fronts;
  final Map<String, dynamic> exit;

  // Contains credentials. Only sent to Core for setup and manual delay tests.
  Map<String, dynamic> toJson() => {'fronts': fronts, 'exit': exit};
}

class AiChainCatalog {
  const AiChainCatalog._(this.nodes, this._definitions);
  const AiChainCatalog.empty() : this._(const [], const {});

  final List<AiChainNode> nodes;
  final Map<AiChainRef, Map<String, dynamic>> _definitions;

  AiChainRoute? resolve(AiChain chain) {
    if (!chain.isValid) return null;
    final exit = _definitions[chain.exit];
    if (exit == null) return null;
    final endpoints = {_endpoint(exit)};
    final fronts = <Map<String, dynamic>>[];
    for (final ref in chain.fronts) {
      final definition = _definitions[ref];
      if (definition == null || !endpoints.add(_endpoint(definition))) {
        return null;
      }
      fronts.add(definition);
    }
    return AiChainRoute._(List.unmodifiable(fronts), exit);
  }

  (String, int) _endpoint(Map<String, dynamic> definition) {
    final host = (definition['server'] as String).toLowerCase().replaceFirst(
      RegExp(r'\.$'),
      '',
    );
    return (host, int.parse(definition['port'].toString(), radix: 10));
  }
}

typedef _Source = ({int id, String label, Object? proxies, Object? providers});

Future<AiChainCatalog> loadAiChainCatalog({
  required Iterable<Profile> profiles,
  required Future<Map<String, dynamic>> Function(int) readConfig,
  Set<int>? only,
}) async {
  final sources = <_Source>[];
  for (final profile in profiles) {
    if (profile.type == ProfileType.custom ||
        only != null && !only.contains(profile.id)) {
      continue;
    }
    final expire = profile.subscriptionInfo?.expire ?? 0;
    if (expire > 0 && expire <= DateTime.now().millisecondsSinceEpoch ~/ 1000) {
      continue;
    }
    try {
      final raw = await readConfig(profile.id);
      final label = profile.realLabel;
      sources.add((
        id: profile.id,
        label: _safeLabel(label) ? label : profile.id.toString(),
        proxies: raw['proxies'],
        providers: raw['proxy-providers'],
      ));
    } on Object {
      // An unavailable source leaves its references unresolved, never rebound.
      continue;
    }
  }
  if (sources.isEmpty) return const AiChainCatalog.empty();
  return compute(_buildCatalog, sources);
}

AiChainCatalog _buildCatalog(List<_Source> sources) {
  final nodes = <AiChainNode>[];
  final definitions = <AiChainRef, Map<String, dynamic>>{};
  for (final source in sources) {
    final unique = <String, (String?, Map<String, dynamic>)?>{};

    void collect(Object? items, [String? provider]) {
      if (items is! List) return;
      for (final item in items) {
        if (item is! Map<String, dynamic>) continue;
        final name = item['name'];
        if (name is! String || !_safeLabel(name)) continue;
        if (unique.containsKey(name) || !_standalone(item)) {
          unique[name] = null;
          continue;
        }
        unique[name] = (provider, item);
      }
    }

    collect(source.proxies);
    if (source.providers case final Map declared) {
      for (final entry in declared.entries) {
        final provider = entry.value;
        if (entry.key is! String ||
            provider is! Map ||
            provider['type'] != 'inline' ||
            provider.keys.any(
              (key) => !_inlineFields.contains(_key(key.toString())),
            )) {
          continue;
        }
        collect(provider['payload'], entry.key as String);
      }
    }
    for (final MapEntry(key: name, value: entry) in unique.entries) {
      if (entry == null) continue;
      final (provider, definition) = entry;
      final ref = AiChainRef(
        profileId: source.id,
        name: name,
        fingerprint: _identity([source.id, provider, definition]),
      );
      nodes.add(
        AiChainNode(
          ref: ref,
          profileLabel: source.label,
          type: definition['type'] as String,
        ),
      );
      definitions[ref] = definition;
    }
  }
  return AiChainCatalog._(List.unmodifiable(nodes), definitions);
}

const _inlineFields = {'type', 'payload', 'health-check'};

const _types = {
  'anytls',
  'ss',
  'ssr',
  'socks5',
  'http',
  'vmess',
  'vless',
  'trojan',
  'snell',
};
const _networks = {'', 'tcp', 'ws', 'grpc', 'h2', 'http', 'httpupgrade'};
const _excludedOptions = {
  'dialer-proxy',
  'plugin',
  'plugin-opts',
  'certificate',
  'private-key',
  'interface-name',
  'routing-mark',
  'xhttp-opts',
};

String _key(String value) => value.toLowerCase().replaceAll('_', '-');

final _invalidHost = RegExp(r'[\s:/@\[\]]');
final _decimal = RegExp(r'^[0-9]+$');

bool _standalone(Map<String, dynamic> definition) {
  if (!_types.contains(definition['type'])) return false;
  final server = definition['server'];
  if (server is! String || server.isEmpty || server.contains(_invalidHost)) {
    return false;
  }
  final rawPort = definition['port'].toString();
  if (!_decimal.hasMatch(rawPort)) return false;
  final port = int.tryParse(rawPort, radix: 10);
  if (port == null || port < 1 || port > 65535) return false;
  for (final key in definition.keys) {
    final option = _key(key);
    if (_excludedOptions.contains(option) ||
        option == 'network' && !_networks.contains(definition[key])) {
      return false;
    }
  }
  return true;
}

Object? _canonical(Object? value) => switch (value) {
  Map() => {
    for (final key in value.keys.cast<String>().toList()..sort())
      key: _canonical(value[key]),
  },
  List() => [for (final item in value) _canonical(item)],
  _ => value,
};

String _identity(Object? value) =>
    sha256.convert(utf8.encode(jsonEncode(_canonical(value)))).toString();
