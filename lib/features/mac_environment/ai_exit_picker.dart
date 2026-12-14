import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/selection_sheet.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_exit.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
import 'package:fl_clash/ui/icons/icons.dart';
import 'package:fl_clash/widgets/widgets.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

Future<void> showAiExitPicker(BuildContext context) async {
  final container = ProviderScope.containerOf(context, listen: false);
  final profileId = container.read(currentProfileProvider)?.id;
  if (profileId == null) return;
  final pick = await showNestedSheet<String>(
    context,
    builder: (_) => _AiExitPicker(profileId: profileId),
  );
  if (pick == null || !context.mounted) return;
  await container
      .read(macEnvironmentProvider.notifier)
      .changeAiExit(profileId, pick);
}

class _AiExitPicker extends ConsumerWidget {
  const _AiExitPicker({required this.profileId});

  final int profileId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = context.appLocalizations;
    final active =
        ref.watch(aiGuardActiveProvider) &&
        !ref.watch(safeModeProvider) &&
        ref.watch(runTimeProvider) != null &&
        ref.watch(currentProfileProvider.select((profile) => profile?.id)) ==
            profileId;
    final group = active
        ? ref.watch(
            groupsProvider.select(
              (groups) => groups.getGroup(aiGuardGroupName),
            ),
          )
        : null;
    final proxies = group?.type == GroupType.Selector
        ? group!.all
        : const <Proxy>[];
    final nodes = {
      for (final proxy in proxies.where(isAiExitNode)) proxy.name: proxy,
    };
    return SelectionSheet<String>(
      title: strings.macEnvDedicatedExit,
      actions: [
        if (nodes.isNotEmpty)
          _TestAll(nodes: nodes.values.toList(), testUrl: group?.testUrl),
      ],
      emptyLabel: group == null
          ? strings.macEnvExitPending
          : strings.macEnvExitEmpty,
      sections: [
        SelectionSection(
          items: nodes.keys.toList(),
          subtitleBuilder: (_, name) => nodes[name]?.type,
        ),
        if (nodes.isNotEmpty && proxies.any((p) => p.name == 'REJECT'))
          const SelectionSection(items: ['REJECT']),
      ],
      selectedOf: (_) => group?.now,
      labelBuilder: (name) => name == 'REJECT' ? strings.macEnvExitBlock : name,
      titleBuilder: (name, title) => name == 'REJECT'
          ? title
          : Row(
              spacing: 8,
              children: [
                Expanded(child: title),
                _NodeLatency(proxy: nodes[name]!, testUrl: group?.testUrl),
              ],
            ),
      onSelected: (name) => Navigator.of(context).pop(name),
    );
  }
}

class _TestAll extends ConsumerWidget {
  const _TestAll({required this.nodes, this.testUrl});

  final List<Proxy> nodes;
  final String? testUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final testing = ref.watch(
      delayTestingGroupsProvider.select(
        (groups) => groups.contains(aiGuardGroupName),
      ),
    );
    final url = ref.watch(realTestUrlProvider(testUrl));
    final pending = pendingDelayTestsProvider.select(
      (jobs) =>
          nodes.any((node) => jobs.containsKey(delayTestKey(url, node.name))),
    );
    final busy = testing || ref.watch(pending);
    final strings = context.appLocalizations;
    return IconButton(
      key: const ValueKey('ai-test-all'),
      tooltip: strings.aiTestAll,
      icon: testing
          ? ActivityIndicator(size: 16, semanticLabel: strings.loading)
          : const GlyphIcon(AppGlyphs.bolt),
      onPressed: busy
          ? null
          : () async {
              if (ref.read(pending)) return;
              final jobs = ref.read(delayTestingGroupsProvider.notifier);
              if (!jobs.start(aiGuardGroupName)) return;
              try {
                await ref
                    .read(proxiesActionProvider.notifier)
                    .delayTest(nodes, testUrl);
              } finally {
                jobs.stop(aiGuardGroupName);
              }
            },
    );
  }
}

class _NodeLatency extends ConsumerWidget {
  const _NodeLatency({required this.proxy, this.testUrl});

  final Proxy proxy;
  final String? testUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final name = proxy.name;
    final delay = ref.watch(delayProvider(proxyName: name, testUrl: testUrl));
    final phaseProvider = delayTestPhaseProvider(
      proxyName: name,
      testUrl: testUrl,
    );
    final phase = ref.watch(phaseProvider);
    final strings = context.appLocalizations;
    final colors = context.colorScheme;
    return Tooltip(
      message: '${strings.aiTestOne} · $name',
      child: PressSurface(
        key: ValueKey('ai-test-node-$name'),
        shape: AppShape.full,
        fill: context.raisedSurfaceLevel.colorOf(colors),
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
        minimum: const BoxConstraints(minWidth: 32, minHeight: 32),
        onPressed: () {
          if (phase != null ||
              ref.read(phaseProvider) != null ||
              ref.read(delayTestingGroupsProvider).contains(aiGuardGroupName)) {
            return;
          }
          ref
              .read(proxiesActionProvider.notifier)
              .proxyDelayTest(proxy, testUrl);
        },
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            if (phase != null)
              ActivityIndicator(size: 14, semanticLabel: strings.loading)
            else
              GlyphIcon(AppGlyphs.bolt, size: 14, color: colors.primary),
            if (delay != null && delay != 0)
              Text(
                delay < 0 ? delayFailureText(delay, strings) : '$delay ms',
                style: AppTextStyle.footnote
                    .of(context, emphasized: true)
                    .toTabular
                    .copyWith(
                      color: phase == null
                          ? colors.delayColor(delay)
                          : colors.onSurfaceVariant,
                    ),
              ),
          ],
        ),
      ),
    );
  }
}
