import 'package:fl_clash/common/ai_guard_config.dart';
import 'package:fl_clash/enum/enum.dart';
import 'package:fl_clash/models/models.dart';

final _aiGroupName = RegExp(
  r'(^|[^A-Za-z])AI([^A-Za-z]|$)|Claude|Anthropic|OpenAI|GPT|人工智能',
  caseSensitive: false,
);

const _builtIns = {'DIRECT', 'REJECT', 'REJECT-DROP', 'PASS', 'COMPATIBLE'};

bool isAiExitNode(Proxy proxy) =>
    proxy.name.isNotEmpty &&
    !_builtIns.contains(proxy.name) &&
    GroupTypeExtension.getGroupType(proxy.type) == null &&
    !const {
      'direct',
      'reject',
      'rejectdrop',
      'pass',
      'compatible',
      'dns',
    }.contains(proxy.type.toLowerCase());

/// The proxy the guard's group holds now; null while it blocks AI traffic.
String? aiGuardExitOf(List<Group> groups) =>
    switch (groups.getGroup(aiGuardGroupName)?.now) {
      final now? when now.isNotEmpty && !_builtIns.contains(now) => now,
      _ => null,
    };

/// The proxy the profile's own AI group reaches through its picks, for the
/// guard's group to start on. None when that path ends in a built-in.
String? aiGuardExitSeed(List<Group> groups) {
  final source = groups
      .where(
        (group) =>
            group.name != aiGuardGroupName && _aiGroupName.hasMatch(group.name),
      )
      .firstOrNull;
  final guard = groups.getGroup(aiGuardGroupName);
  if (source == null || guard == null) return null;
  final seen = <String>{};
  var current = source;
  while (seen.add(current.name)) {
    final now = current.now;
    if (now == null || now.isEmpty || _builtIns.contains(now)) return null;
    final next = groups.getGroup(now);
    if (next == null) {
      return guard.all.any((proxy) => proxy.name == now) ? now : null;
    }
    current = next;
  }
  return null;
}
