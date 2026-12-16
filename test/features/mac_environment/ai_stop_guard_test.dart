import 'dart:async';
import 'dart:io';

import 'package:fl_clash/features/mac_environment/ai_stop_guard.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:fl_clash/models/common.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Setup extends SetupAction {
  final changes = <bool>[];

  @override
  void build() {}

  @override
  Future<bool> setRunning(bool running, {bool initialize = false}) async {
    changes.add(running);
    return true;
  }
}

class _System extends SystemAction {
  var exits = 0;

  @override
  Future<void> handleExit([bool needSave = true]) async => exits++;
}

TrackerInfo _link(
  String host, {
  String process = '',
  String via = 'Proxy',
  bool closed = false,
}) => TrackerInfo(
  id: host,
  start: DateTime.utc(2026),
  metadata: Metadata(host: host, process: process),
  chains: [via],
  rule: 'DomainSuffix',
  rulePayload: '',
  closedAt: closed ? DateTime.utc(2026, 1, 2) : null,
);

void main() {
  final apps = parseMacProcesses(
    '80001 501 Sat Dec 12 02:43:21 2026 /Applications/ChatGPT.app/Contents/MacOS/ChatGPT\n'
    '80002 501 Sat Dec 12 02:43:21 2026 /Applications/Claude.app/Contents/MacOS/Claude\n'
    '80003 501 Sat Dec 12 02:43:21 2026 /usr/local/bin/codex\n'
    '80004 501 Sat Dec 12 02:43:21 2026 /Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    const {...aiAppLabels, 'Google Chrome': 'Google Chrome'},
  );

  AiStopGuard guard({
    Future<List<MacProcess>> Function()? processes,
    Future<List<TrackerInfo>> Function()? connections,
    Future<AiStopDecision> Function(AiStopRisk)? prompt,
  }) => AiStopGuard(
    readProcesses: processes ?? () async => apps,
    readConnections: connections ?? () async => [],
    prompt: prompt ?? (_) async => AiStopDecision.keep,
    timeout: const Duration(milliseconds: 50),
  );

  test(
    'an idle CLI installed through npm or a version directory needs review',
    () async {
      const binary =
          '/opt/node_modules/@anthropic-ai/claude-code/bin/claude.exe';
      const native = '/home/dev/.local/share/claude/versions/2.1.0';
      final mac = ProcessMacSettingsAdapter(
        isMacOS: true,
        runner: (command, args, {input}) async {
          expect(command, '/bin/ps');
          return ProcessResult(
            1,
            0,
            [
              for (final (i, path) in [
                binary,
                native,
                '/tmp/claude.exe',
                '$binary.backup',
                '/tmp/node_modules/some-other-tool/bin/claude.exe',
              ].indexed)
                '${pid + i + 1} 501 Sat Dec 12 02:43:21 2026 $path',
            ].join('\n'),
            '',
          );
        },
      );
      final review = guard(processes: mac.detectAiProcesses);
      final risk = await review.scan();
      expect(risk.apps.map((app) => app.path), [binary, native]);
      expect(risk.apps.map((app) => app.label), everyElement('Claude Code'));
      expect(await review.allow(current: () => true), isFalse);
    },
  );

  test(
    'idle AI desktop and CLI processes block, an idle browser does not',
    () async {
      final risk = await guard().scan();
      expect(risk.apps.map((app) => app.label), ['ChatGPT', 'Claude', 'Codex']);
      expect(risk.apps.first.pid, 80001);
      expect(risk.apps.first.path, endsWith('/MacOS/ChatGPT'));
      expect(risk.hosts, isEmpty);
      expect(await guard().allow(current: () => true), isFalse);
      expect(
        await guard(
          processes: () async => [apps.last],
        ).allow(current: () => true),
        isTrue,
      );
    },
  );

  test(
    'live AI links include unknown apps but omit closed and self probes',
    () async {
      final risk = await guard(
        processes: () async => [],
        connections: () async => [
          _link('chatgpt.com', process: 'Google Chrome'),
          _link('chatgpt.com'),
          _link('api.anthropic.com', via: 'DIRECT'),
          _link('claude.ai', closed: true),
          _link('gemini.google.com', process: 'FlClash'),
          _link('gemini.google.com', process: 'FlClash Guard'),
          _link('example.com', process: 'Firefox'),
          _link('fakechatgpt.com'),
        ],
      ).scan();
      expect(risk.apps, isEmpty);
      expect(risk.hosts, ['api.anthropic.com', 'chatgpt.com']);
      expect(risk.needsReview, isTrue);
    },
  );

  test('retry resamples both sources before a clean stop', () async {
    var ps = 0;
    var core = 0;
    final risks = <AiStopRisk>[];
    final gate = guard(
      processes: () async => ++ps == 1 ? apps : [],
      connections: () async => ++core == 2 ? [_link('claude.ai')] : [],
      prompt: (risk) async {
        risks.add(risk);
        return AiStopDecision.retry;
      },
    );
    expect(await gate.allow(current: () => true), isTrue);
    expect(risks.first.apps, isNotEmpty);
    expect(risks.last.hosts, ['claude.ai']);
    expect((ps, core), (3, 3));
  });

  test('an empty process table and a lost core require a decision', () async {
    final adapter = ProcessMacSettingsAdapter(
      isMacOS: true,
      runner: (_, _, {input}) async => ProcessResult(100, 0, '', ''),
    );
    final gate = guard(
      processes: adapter.detectAiProcesses,
      connections: () async => [_link('claude.ai')],
    );
    final risk = await gate.scan();
    expect(risk.unknown, isTrue);
    expect(risk.hosts, ['claude.ai']);
    expect(await gate.allow(current: () => true), isFalse);
    final timeout = await guard(
      connections: () => Completer<List<TrackerInfo>>().future,
    ).scan();
    expect(timeout.unknown, isTrue);
    expect(timeout.apps, isNotEmpty);
    expect(
      await guard(
        connections: () => throw StateError('disconnected'),
        processes: () async => [],
      ).allow(current: () => true),
      isFalse,
    );
  });

  test(
    'the same confirmation cannot authorize two requests or a newer run',
    () async {
      var current = true;
      final prompted = Completer<void>();
      final decision = Completer<AiStopDecision>();
      final gate = guard(
        prompt: (_) {
          prompted.complete();
          return decision.future;
        },
      );
      final first = gate.allow(current: () => current);
      await prompted.future;
      expect(await gate.allow(current: () => true), isFalse);
      current = false;
      decision.complete(AiStopDecision.override);
      expect(await first, isFalse);
    },
  );

  group('manual stop and exit share one review before any cleanup', () {
    late _Setup setup;
    late _System system;
    late AiStopDecision choice;
    late int prompts;
    late ProviderContainer container;
    late bool running;

    setUp(() {
      choice = AiStopDecision.keep;
      prompts = 0;
      running = true;
      container = ProviderContainer(
        overrides: [
          setupActionProvider.overrideWith(_Setup.new),
          systemActionProvider.overrideWith(_System.new),
          isStartProvider.overrideWith((_) => running),
          aiStopGuardProvider.overrideWithValue(
            guard(
              prompt: (_) async {
                prompts++;
                return choice;
              },
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      setup = container.read(setupActionProvider.notifier) as _Setup;
      system = container.read(systemActionProvider.notifier) as _System;
    });

    test('normal stop defaults to keeping the core running', () async {
      final common = container.read(commonActionProvider.notifier);
      common.toggleRunning();
      await Future<void>.delayed(Duration.zero);
      expect(prompts, 1);
      expect(setup.changes, isEmpty);
      choice = AiStopDecision.override;
      common.toggleRunning();
      await Future<void>.delayed(Duration.zero);
      expect(prompts, 2);
      expect(setup.changes, [false]);
    });

    test('blocked manual quit never starts the exit watchdog', () async {
      await system.requestUserExit();
      expect(system.exits, 0);
      choice = AiStopDecision.override;
      await system.requestUserExit();
      expect(system.exits, 1);
      expect(prompts, 2);
    });

    test(
      'an already stopped proxy and forced cleanup do not open dialogs',
      () async {
        await system.handleExit();
        running = false;
        await system.requestUserExit();
        expect(system.exits, 2);
        expect(prompts, 0);
      },
    );
  });
}
