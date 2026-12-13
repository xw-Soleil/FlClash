import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/features/form/selection_sheet.dart';
import 'package:fl_clash/features/mac_environment/ai_guard_exit.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_provider.dart';
import 'package:fl_clash/models/models.dart';
import 'package:fl_clash/providers/providers.dart';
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
                _NodeLatency(name: name, testUrl: group?.testUrl),
              ],
            ),
      onSelected: (name) => Navigator.of(context).pop(name),
    );
  }
}

class _NodeLatency extends ConsumerWidget {
  const _NodeLatency({required this.name, this.testUrl});

  final String name;
  final String? testUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final delay = ref.watch(delayProvider(proxyName: name, testUrl: testUrl));
    if (delay == null || delay == 0) return const SizedBox.shrink();
    return Text(
      delay < 0
          ? delayFailureText(delay, context.appLocalizations)
          : '$delay ms',
      style: AppTextStyle.footnote
          .of(context)
          .copyWith(color: context.colorScheme.delayColor(delay)),
    );
  }
}
