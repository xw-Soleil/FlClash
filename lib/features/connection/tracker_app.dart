import 'package:fl_clash/models/common.dart';
import 'package:path/path.dart' as p;

typedef TrackerApp = ({String name, String? iconPath});

TrackerApp trackerApp(Metadata metadata) {
  final path = metadata.processPath.trim();
  final process = metadata.process.trim();
  final bare = (name: process, iconPath: null);
  if (path.isEmpty || path.contains('\u0000')) return bare;
  final parts = p.posix.split(path);
  if (parts.contains('..') || parts.contains('.')) return bare;
  final index = parts.indexWhere((part) => part.endsWith('.app'));
  if (index < 0 ||
      !path.startsWith('/') ||
      index + 2 >= parts.length ||
      parts[index + 1] != 'Contents') {
    return bare;
  }
  final app = p.posix.basenameWithoutExtension(parts[index]);
  if (app.isEmpty ||
      process.isNotEmpty &&
          process != app &&
          process != parts.last &&
          process != path) {
    return bare;
  }
  return (name: app, iconPath: p.posix.joinAll(parts.take(index + 1)));
}
