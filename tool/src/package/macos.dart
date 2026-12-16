import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;

import 'context.dart';
import 'steps.dart';

const macosProductsPath = 'build/macos/Build/Products/Release';

Directory macosBundle(String products, Map<String, dynamic> config) {
  final names = [
    for (final item in config['contents'] as List)
      if (item case {
        'type': 'file',
        'path': final String path,
      } when path.endsWith('.app'))
        path,
  ];
  if (names.length != 1 || p.basename(names.single) != names.single) {
    throw const PackageError('DMG config must name one .app bundle');
  }
  final app = Directory(p.join(products, names.single));
  if (!app.existsSync()) throw PackageError('Missing bundle: ${app.path}');
  return app;
}

void verifyMacCoreRevision(String buildInfo, String expected) {
  final revisions = RegExp(
    r'^\s*build\s+vcs\.revision=(\S+)\s*$',
    multiLine: true,
  ).allMatches(buildInfo).map((match) => match[1]).toSet();
  if (revisions.length != 1 || revisions.single != expected) {
    throw PackageError(
      'FlClashCore must be built from $expected. '
      'Check the setup hook cache and Go VCS stamping before packaging.',
    );
  }
}

/// appdmg writes the window layout into `.DS_Store` itself, so packaging
/// never drives Finder.
TargetPlan planDmg(PackageContext context) {
  final config = context.makeConfig('dmg');
  final name = context.assetName(context.arch, 'dmg');
  final stage = context.stagingPath('dmg');
  final spec = p.join(stage, 'appdmg.json');
  final output = context.outputPath(name);

  return TargetPlan(
    steps: [
      Task(
        'copy the .app from $macosProductsPath into $stage and write $spec',
        () async {
          await recreateDirectory(stage);
          final app = macosBundle(context.path(macosProductsPath), config);
          await Command('cp', ['-RH', app.path, stage]).run(verbose: false);
          if (context.line == ReleaseLine.dev) {
            final core = p.join(
              stage,
              p.basename(app.path),
              'Contents',
              'MacOS',
              'FlClashCore',
            );
            verifyMacCoreRevision(
              await capture('go', ['version', '-m', core]),
              context.commit,
            );
          }
          File(spec).writeAsStringSync(jsonEncode(config));
          final previous = File(output);
          if (previous.existsSync()) previous.deleteSync();
        },
      ),
      Command('appdmg', [spec, output]),
    ],
    artifacts: [PlannedArtifact(name: name, arch: context.arch)],
  );
}
