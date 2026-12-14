import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/ai_chain.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:fl_clash/core/interface.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/mac_environment/ai_chain_controller.dart';
import 'package:fl_clash/models/profile.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../../helpers/app_paths.dart';
import '../../helpers/test_profiles.dart';

class _Core extends Fake implements CoreHandlerInterface {
  AiChainReport? report;
  String exitHost = 'exit.example';
  bool unreadable = false;
  final reads = <int>[];
  final tested = <AiChainSetup>[];
  FutureOr<void> Function()? onTest;

  @override
  Future<List<int>> testAiChainDelay(AiChainSetup setup) async {
    tested.add(setup);
    await onTest?.call();
    return [for (final _ in setup.route!.fronts) 120];
  }

  @override
  Future<AiChainReport?> aiChainStatus() async => report;

  @override
  Future<Map<String, dynamic>> readConfig(String path) async {
    final id = int.parse(p.basenameWithoutExtension(path));
    reads.add(id);
    if (id == 2 && unreadable) throw const FormatException('bad file');
    return {
      'proxies': [
        for (final host in id == 1 ? ['a.example', 'b.example'] : [exitHost])
          {
            'name': host == 'b.example' ? 'backup' : 'same',
            'server': host,
            'port': 443,
            'type': 'socks5',
            'password': 'never-write-this',
          },
      ],
    };
  }
}

class _Setup extends SetupAction {
  int calls = 0;

  @override
  void build() {}

  @override
  Future<bool> applyProfile({
    bool silence = false,
    bool force = false,
    Future<void> Function()? preloadInvoke,
  }) async {
    expect(force, isTrue);
    calls++;
    return true;
  }
}

void main() {
  late File file;
  late _Core core;
  late ProviderContainer container;
  late AiChainController controller;
  late AiChain chain;

  ProviderContainer launch({bool safe = false, bool running = true}) {
    final scope = ProviderContainer(
      overrides: [
        safeModeProvider.overrideWithValue(safe),
        coreHandlerProvider.overrideWithValue(CoreController.scoped(core)),
        aiChainFileProvider.overrideWith((_) async => file),
        runTimeProvider.overrideWithBuild((_, _) => running ? 1 : null),
        setupActionProvider.overrideWith(_Setup.new),
        profilesProvider.overrideWith(
          () => TestProfiles([
            for (final id in [1, 2, 3])
              Profile(
                id: id,
                label: 'source-$id',
                autoUpdateDuration: const Duration(days: 1),
              ),
          ]),
        ),
      ],
    );
    addTearDown(scope.dispose);
    return scope;
  }

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('chain-controller-');
    addTearDown(() => dir.delete(recursive: true));
    await useAppPaths(dir);
    file = File(p.join(dir.path, 'ai-chain.json'));
    core = _Core();
    container = launch();
    controller = container.read(aiChainProvider.notifier);
    final nodes = (await controller.loadCatalog(only: {1, 2})).nodes;
    chain = AiChain(fronts: [nodes[0].ref, nodes[1].ref], exit: nodes[2].ref);
    core.reads.clear();
  });

  test('preview resolves the draft in order without applying it', () async {
    final draft = AiChain(
      fronts: chain.fronts.reversed.toList(),
      exit: chain.exit,
    );
    expect(await controller.testDelay(draft), [120, 120]);
    expect(core.reads, [1, 2]);
    final setup = core.tested.single;
    expect(setup.id, draft.id);
    expect(setup.route!.fronts.map((node) => node['server']), [
      'b.example',
      'a.example',
    ]);
    expect(setup.route!.exit['server'], 'exit.example');
    expect(container.read(aiChainProvider), isNull);
    expect(await file.exists(), isFalse);
    expect((container.read(setupActionProvider.notifier) as _Setup).calls, 0);
  });

  test('an unavailable, stopped or stale draft cannot be probed', () async {
    for (final scope in [launch(safe: true), launch(running: false)]) {
      await expectLater(
        scope.read(aiChainProvider.notifier).testDelay(chain),
        throwsA(isA<MessageException>()),
      );
    }
    expect(core.reads, isEmpty);
    core.exitHost = 'changed.example';
    await expectLater(
      controller.testDelay(chain),
      throwsA(isA<MessageException>()),
    );
    expect(core.tested, isEmpty);
  });

  test(
    'summary and editor previews share a queue independent of saves',
    () async {
      final started = Completer<void>();
      final release = Completer<void>();
      core.onTest = () async {
        if (!started.isCompleted) {
          started.complete();
          await release.future;
        }
      };
      final active = AiChain(fronts: [chain.fronts.first], exit: chain.exit);
      final single = controller.testDelay(active);
      await started.future;
      final batch = controller.testDelay(chain);
      await controller.save(null);
      expect(core.reads, [1, 2]);
      expect(core.tested.single.id, active.id);
      release.complete();
      expect(await single, [120]);
      expect(await batch, [120, 120]);
      expect(core.tested.last.id, chain.id);
    },
  );

  test('changing groups or selection keeps the same draft valid', () async {
    core.onTest = () => container
        .read(profilesProvider.notifier)
        .updateProfile(
          1,
          (p) => p.copyWith(
            selectedMap: {'group': 'backup'},
            unfoldSet: {'group'},
            currentGroupName: 'group',
          ),
        );
    expect(await controller.testDelay(chain), [120, 120]);
  });

  final changes = <String, Profile Function(Profile)?>{
    'a source type change': (p) => p.copyWith(type: ProfileType.url),
    'a new source URL': (p) => p.copyWith(url: 'https://changed.example'),
    'a subscription update': (p) =>
        p.copyWith(lastUpdateDate: DateTime.utc(2026)),
    'an expiry change': (p) => p.copyWith(
      subscriptionInfo: const SubscriptionInfo(expire: 4102444800),
    ),
    'a restart': null,
  };
  for (final change in changes.keys) {
    test('$change invalidates running and queued previews', () async {
      final started = Completer<void>();
      final release = Completer<void>();
      core.onTest = () {
        started.complete();
        return release.future;
      };
      Future<void> rejected() => expectLater(
        controller.testDelay(chain),
        throwsA(isA<MessageException>()),
      );
      final first = rejected();
      await started.future;
      final queued = rejected();
      final update = changes[change];
      if (update != null) {
        container.read(profilesProvider.notifier).updateProfile(2, update);
      } else {
        final clock = container.read(runTimeProvider.notifier);
        clock.value = null;
        await container.pump();
        clock.value = 0;
      }
      release.complete();
      await Future.wait([first, queued]);
      expect(core.tested, hasLength(1));
      expect(core.reads, [1, 2]);
      core.onTest = null;
      expect(await controller.testDelay(chain), [120, 120]);
      expect(await file.exists(), isFalse);
    });
  }

  test(
    'serial saves leave one private file and restart preserves the latest chain',
    () async {
      final first = AiChain(fronts: [chain.fronts.last], exit: chain.exit);
      await Future.wait([controller.save(first), controller.save(chain)]);
      expect(container.read(aiChainProvider), chain);
      expect(file.parent.listSync().map((f) => f.path), [file.path]);
      expect((await file.stat()).mode & 0x1ff, 0x180);
      final content = await file.readAsString();
      expect(jsonDecode(content), chain.toJson());
      expect(content, isNot(contains('never-write-this')));
      expect(core.reads, [1, 2, 1, 2]);
      final restarted = launch();
      final restored = restarted.read(aiChainProvider.notifier);
      await restored.preload();
      expect(restarted.read(aiChainProvider), chain);
      expect(
        (await restored.resolve(chain)).route!.exit['password'],
        'never-write-this',
      );
      await restored.save(null);
      expect(await file.exists(), isFalse);
      await controller.preload();
      expect(container.read(aiChainProvider), isNull);
    },
  );

  test(
    'failed replacement leaves the previous selection usable and cleans staging',
    () async {
      await controller.save(chain);
      final saved = await file.rename('${file.path}.old');
      final conflict = await Directory(file.path).create();
      final next = AiChain(fronts: [chain.fronts.last], exit: chain.exit);
      await expectLater(
        controller.save(next),
        throwsA(isA<FileSystemException>()),
      );
      expect(container.read(aiChainProvider), chain);
      expect(
        file.parent.listSync().map((f) => f.path),
        unorderedEquals([conflict.path, saved.path]),
      );
      await conflict.delete();
      await saved.rename(file.path);
      await controller.save(next);
      expect(jsonDecode(await file.readAsString()), next.toJson());
    },
  );

  test(
    'corrupt data keeps an explicit blocked setup instead of disabling the chain',
    () async {
      for (final text in ['{', 'null', '{}', '{"fronts":[]}']) {
        await file.writeAsString(text);
        await controller.preload();
        final blocked = container.read(aiChainProvider)!;
        expect(blocked.isValid, isFalse);
        expect((await controller.resolve(blocked)).toWire(), {
          'id': blocked.id,
        });
        expect(await file.readAsString(), text);
      }
      expect(core.reads, isEmpty);
    },
  );

  test(
    'an excluded Wi-Fi network cannot suspend an active strict chain',
    () async {
      final suspension = container.listen(suspendProvider, (_, _) {});
      container.read(excludeSSIDsProvider.notifier).update((_) => ['Office']);
      container.read(currentSSIDProvider.notifier).update((_) => 'Office');
      await controller.save(chain);
      expect(suspension.read(), isTrue);
      container.read(aiGuardActiveProvider.notifier).value = true;
      expect(suspension.read(), isFalse);
      await controller.save(null);
      expect(suspension.read(), isTrue);
    },
  );

  test('safe mode never loads or clears an existing chain', () async {
    await controller.save(chain);
    final scope = launch(safe: true);
    final safe = scope.read(aiChainProvider.notifier);
    await safe.preload();
    expect(scope.read(aiChainProvider), isNull);
    await expectLater(safe.save(null), throwsA(isA<MessageException>()));
    expect(jsonDecode(await file.readAsString()), chain.toJson());
  });

  test(
    'changed or unreadable source blocks the route and rejects a stale save',
    () async {
      await controller.save(chain);
      core.exitHost = 'new.example';
      expect((await controller.resolve(chain)).route, isNull);
      await expectLater(
        controller.save(chain),
        throwsA(isA<MessageException>()),
      );
      expect(jsonDecode(await file.readAsString()), chain.toJson());
      core.unreadable = true;
      expect((await controller.resolve(chain)).toWire(), {'id': chain.id});
      expect(container.read(aiChainProvider), chain);
    },
  );

  test(
    'source revisions follow only the bound subscriptions while guarding',
    () async {
      await controller.save(chain);
      AiChainSources? revision() => container.read(aiChainSourcesProvider);
      expect(revision(), isNull);
      container.read(aiGuardActiveProvider.notifier).value = true;
      final profiles = container.read(profilesProvider.notifier);
      final first = revision();
      expect(first, isNotNull);
      await profiles.del(3);
      expect(revision(), first);
      profiles.updateProfile(
        1,
        (p) => p.copyWith(lastUpdateDate: DateTime(2026)),
      );
      final updated = revision();
      expect(updated, isNot(first));
      profiles.updateProfile(
        1,
        (p) => p.copyWith(subscriptionInfo: const SubscriptionInfo(expire: 1)),
      );
      final expired = revision();
      expect(expired, isNot(updated));
      expect((await controller.resolve(chain)).route, isNull);
      await profiles.del(2);
      expect(revision(), isNot(expired));
      container.read(aiGuardActiveProvider.notifier).value = false;
      expect(revision(), isNull);
    },
  );

  test(
    'only an in-range report for the current ordered chain is shown',
    () async {
      container.read(aiGuardActiveProvider.notifier).value = true;
      await controller.save(chain);
      core.report = (id: chain.id, now: 'AI#2');
      final index = container.listen(aiChainActiveIndexProvider, (_, _) {});
      await container.read(aiChainReportProvider.future);
      expect(index.read(), 1);
      final next = AiChain(
        fronts: chain.fronts.reversed.toList(),
        exit: chain.exit,
      );
      await controller.save(next);
      expect(index.read(), isNull);
      await container.read(aiChainReportProvider.future);
      expect(index.read(), isNull);
      for (final now in ['REJECT', 'AI#3', 'bad', 'AI#1']) {
        core.report = (id: next.id, now: now);
        container.invalidate(aiChainReportProvider);
        await container.read(aiChainReportProvider.future);
        expect(index.read(), now == 'AI#1' ? 0 : null);
      }
      expect((container.read(setupActionProvider.notifier) as _Setup).calls, 2);
    },
  );
}
