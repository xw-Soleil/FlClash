import 'dart:convert';

import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

const _base = {'type': 'anytls', 'port': 443};
const _entry = {..._base, 'password': 'front-secret'};
const _front = {..._entry, 'name': 'shared', 'server': 'front.example'};
const _alternate = {..._entry, 'name': 'second', 'server': 'second.example'};
const _exit = {
  ..._base,
  'name': 'shared',
  'server': 'exit.example',
  'password': 'exit-secret',
};

Profile _profile(int id) => Profile(
  id: id,
  label: 'Source $id',
  type: ProfileType.url,
  url: 'https://example.org/source/$id?token=test-secret',
  autoUpdateDuration: const Duration(hours: 1),
);

Future<AiChainCatalog> _load({
  List<Object> fronts = const [_front, _alternate],
  List<Object> exits = const [_exit],
  Map<String, dynamic> providers = const {},
}) => loadAiChainCatalog(
  profiles: [_profile(1), _profile(2)],
  readConfig: (id) async => {
    'proxies': id == 1 ? fronts : exits,
    if (id == 2) 'proxy-providers': providers,
  },
);

AiChain _select(AiChainCatalog catalog) => AiChain(
  fronts: [catalog.nodes[1].ref, catalog.nodes.first.ref],
  exit: catalog.nodes.last.ref,
);

void main() {
  test(
    'only references persist and each hop resolves to its own source',
    () async {
      final catalog = await _load();
      final chain = _select(catalog);
      final saved = jsonEncode(chain);
      expect(saved, isNot(contains('secret')));
      expect(saved, isNot(contains('example')));
      expect(saved, isNot(contains('Source')));
      final restored = AiChain.fromJson(jsonDecode(saved));
      expect(restored.isValid, isTrue);
      expect(restored, chain);
      expect(restored.profileIds, {1, 2});
      expect(restored.exit, chain.exit);
      expect(restored.fronts, chain.fronts);
      expect(catalog.nodes.last.profileLabel, 'Source 2');
      expect(catalog.nodes.last.type, 'anytls');
      expect(catalog.resolve(restored)!.toJson(), {
        'fronts': [_alternate, _front],
        'exit': _exit,
      });
    },
  );

  test(
    'invalid preferences, duplicate references, loops or excess hops block',
    () async {
      final catalog = await _load();
      final chain = _select(catalog);
      final ref = chain.fronts.first.toJson();
      for (final malformed in <Object?>[
        null,
        {},
        'off',
        {...chain.toJson(), 'fronts': []},
        {
          ...chain.toJson(),
          'fronts': [null, ref],
        },
        {
          ...chain.toJson(),
          'fronts': [ref, ref],
        },
        {...chain.toJson(), 'exit': ref},
        {
          ...chain.toJson(),
          'exit': {...ref, 'fingerprint': 'broken'},
        },
        {...chain.toJson(), 'fronts': List.filled(aiChainMaxFronts + 1, ref)},
      ]) {
        final candidate = AiChain.fromJson(malformed);
        expect(candidate.isValid, isFalse);
        expect(catalog.resolve(candidate), isNull);
      }
    },
  );

  test(
    'changed, missing or ambiguous nodes invalidate the entire chain',
    () async {
      final chain = _select(await _load());
      for (final exit in [
        {..._exit, 'name': 'renamed'},
        {..._exit, 'server': 'unknown.example'},
        {..._exit, 'password': 'changed'},
        {..._exit, 'port': 8443},
        {..._exit, 'dialer-proxy': 'DIRECT'},
      ]) {
        expect((await _load(exits: [exit])).resolve(chain), isNull);
      }
      expect((await _load(exits: [])).resolve(chain), isNull);
      expect((await _load(fronts: [_front])).resolve(chain), isNull);
      final duplicate = await _load(exits: [_exit, _exit]);
      expect(duplicate.nodes, hasLength(2));
      expect(duplicate.resolve(chain), isNull);
    },
  );

  test(
    'mapping and list reordering of source nodes preserves identity and front order',
    () async {
      final first = await _load(
        exits: [
          {
            ..._exit,
            'ws-opts': {
              'path': '/a',
              'headers': {'X': 'a', 'Y': 'b'},
            },
          },
        ],
      );
      final second = await _load(
        fronts: [_alternate, _front],
        exits: [
          {
            'ws-opts': {
              'headers': {'Y': 'b', 'X': 'a'},
              'path': '/a',
            },
            ..._exit,
          },
        ],
      );
      final chain = _select(first);
      expect(second.nodes.last.ref, first.nodes.last.ref);
      expect(second.resolve(chain)!.fronts, [_alternate, _front]);
    },
  );

  test(
    'rejects duplicate endpoints even with different subscription ids and names',
    () async {
      final catalog = await _load(
        exits: [
          {
            ..._exit,
            'name': 'alias',
            'server': 'FRONT.example.',
            'port': '443',
          },
        ],
      );
      expect(catalog.resolve(_select(catalog)), isNull);
    },
  );

  test('only reads requested standalone local subscription data', () async {
    final targets = <int>[];
    final catalog = await loadAiChainCatalog(
      profiles: [
        _profile(1),
        _profile(2),
        _profile(3).copyWith(type: ProfileType.custom),
        _profile(
          4,
        ).copyWith(subscriptionInfo: const SubscriptionInfo(expire: 1)),
        _profile(5).copyWith(
          label: 'https://example.org/?token=secret',
          type: ProfileType.file,
        ),
      ],
      only: {2, 3, 4, 5},
      readConfig: (id) async {
        targets.add(id);
        if (id == 2) throw const FormatException('subscription unavailable');
        return {
          'proxies': [_front],
        };
      },
    );
    expect(targets, [2, 5]);
    expect(catalog.nodes.single.profileLabel, '5');
  });

  test(
    'accepts untouched inline payloads and rejects other providers or changed origins',
    () async {
      const inline = {
        'type': 'inline',
        'payload': [_exit],
      };
      final catalog = await _load(
        exits: [],
        providers: {
          'local': inline,
          'remote': {...inline, 'type': 'http', 'url': 'https://example.org'},
          'file': {...inline, 'type': 'file', 'path': '/tmp/test'},
          'filtered': {...inline, 'exclude-filter': 'shared'},
          'modified': {
            ...inline,
            'override': {'dialer-proxy': 'other'},
          },
        },
      );
      final chain = _select(catalog);
      expect(catalog.resolve(chain)!.exit, _exit);
      final moved = await _load(exits: [], providers: {'other': inline});
      expect(moved.resolve(chain), isNull);
      expect((await _load()).resolve(chain), isNull);
    },
  );

  test(
    'pre-chained, file-dependent, non-TCP and pseudo nodes are unavailable',
    () async {
      final unsafe = [
        for (final type in [
          'direct',
          'reject',
          'dns',
          'pass',
          'rematch',
          'ssh',
          'tuic',
          'unknown',
        ])
          {'type': type},
        {'network': 'quic'},
        {'Dialer_Proxy': 'other'},
        {'private-key': 'file'},
        {'Certificate': 'file'},
        {'plugin': 'external'},
        {'port': 0},
        {'port': 65536},
        {'port': '0xff'},
        {'server': ''},
        {'server': '::1'},
        {'server': '[::1]'},
      ];
      final catalog = await _load(
        exits: [
          for (final (i, patch) in unsafe.indexed)
            {..._exit, 'name': 'unsafe-$i', ...patch},
          {..._exit, 'name': 'https://example.org/?token=test'},
        ],
      );
      expect(catalog.nodes.map((node) => node.ref.profileId), [1, 1]);
    },
  );
}
