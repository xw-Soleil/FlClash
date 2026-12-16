import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/constant.dart';
import 'package:path/path.dart' as p;

const processColumns = 'pid=,uid=,lstart=,comm=';
final guardProcessNames = {appName.toLowerCase(), appDisplayName.toLowerCase()};

typedef MacProcess = ({
  String label,
  String path,
  int pid,
  int? uid,
  String? started,
  bool owned,
  bool helper,
});

extension MacProcessDetails on MacProcess {
  bool get canQuit =>
      owned &&
      pid > 1 &&
      started != null &&
      path.startsWith('/') &&
      !path.startsWith('/System/') &&
      !path.startsWith('/Library/PrivilegedHelperTools/') &&
      !path.contains('/$appName.app/') &&
      !path.contains('/$appDisplayName.app/');

  String? get bundle {
    final index = path.indexOf('.app/Contents/');
    return index < 0 ? null : path.substring(0, index + 4);
  }
}

final _fullRow = RegExp(
  r'^(\d+)\s+(\d+)\s+(\w{3}\s+\w{3}\s+\d{1,2}\s+\d\d:\d\d:\d\d\s+\d{4})\s+(.+)$',
);
final _shortRow = RegExp(r'^(\d+)\s+(.+)$');

List<MacProcess> parseMacProcesses(
  String output,
  Map<String, String> names, {
  bool ignoreCase = false,
  Set<String> helpers = const {},
  String Function(String name, String path)? resolveName,
}) {
  final matches = <MacProcess>[];
  int? owner;
  for (final raw in const LineSplitter().convert(output)) {
    final line = raw.trim();
    final full = _fullRow.firstMatch(line);
    final short = full == null ? _shortRow.firstMatch(line) : null;
    final id = int.tryParse(full?[1] ?? short?[1] ?? '') ?? 0;
    final uid = int.tryParse(full?[2] ?? '');
    if (id == pid) {
      owner = uid;
      continue;
    }
    final path = full?[4] ?? short?[2] ?? line;
    final filename = p.posix.basename(path);
    final name = ignoreCase ? filename.toLowerCase() : filename;
    final label = names[resolveName?.call(name, path) ?? name];
    if (label == null) continue;
    matches.add((
      label: label,
      pid: id,
      uid: uid,
      path: path,
      started: full?[3],
      owned: false,
      helper: helpers.contains(name),
    ));
  }
  return [
    for (final m in matches)
      (
        label: m.label,
        pid: m.pid,
        uid: m.uid,
        path: m.path,
        started: m.started,
        owned: owner != null && owner > 0 && m.uid == owner,
        helper: m.helper,
      ),
  ];
}
