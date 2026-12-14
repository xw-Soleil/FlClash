import 'dart:io';

import 'package:fl_clash/common/release_asset.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'steps.dart';

ReleaseLine releaseLineOf(String buildConfig) {
  final config = loadYaml(buildConfig);
  if (config is YamlMap) {
    if (config.containsKey('concord_dir')) return ReleaseLine.rs;
    if (config.containsKey('core_dir')) return ReleaseLine.dev;
  }
  throw const PackageError(
    'build_config.yaml names neither concord_dir nor core_dir',
  );
}

ReleaseLine detectReleaseLine(String root) {
  return releaseLineOf(
    File(p.join(root, 'build_config.yaml')).readAsStringSync(),
  );
}

String pubspecVersionOf(String root) {
  final pubspec = loadYaml(
    File(p.join(root, 'pubspec.yaml')).readAsStringSync(),
  );
  return (pubspec as YamlMap)['version'] as String;
}

String pubspecDescriptionOf(String root) {
  final pubspec = loadYaml(
    File(p.join(root, 'pubspec.yaml')).readAsStringSync(),
  );
  return (pubspec as YamlMap)['description'] as String;
}

enum SourceChange { project, submodules }

class PackageSource {
  const PackageSource._(this.commit, this.changes);

  final String commit;
  final Set<SourceChange> changes;

  static Future<PackageSource> read(String root) async {
    final status = await capture('git', [
      'status',
      '--porcelain=v2',
      '--branch',
      '--no-renames',
      '--untracked-files=normal',
      '--ignore-submodules=none',
    ], workingDirectory: root);
    final oid = RegExp(
      r'^# branch\.oid ([a-f0-9]{40}|[a-f0-9]{64})\r?$',
      multiLine: true,
    ).firstMatch(status);
    if (oid == null) throw const PackageError('cannot identify the Git commit');
    final changes = <SourceChange>{};
    for (final line in status.split('\n')) {
      if (line.isEmpty || line.startsWith('#')) continue;
      // Git's submodule field distinguishes local dependency edits from a staged gitlink.
      if (line.startsWith('1 .M S')) {
        changes.add(SourceChange.submodules);
      } else {
        changes.add(SourceChange.project);
      }
    }
    return PackageSource._(oid[1]!, changes);
  }

  Future<Set<SourceChange>> verify(String root) async {
    final current = await read(root);
    if (current.commit != commit) {
      throw PackageError(
        'HEAD changed from $commit to ${current.commit} during packaging. '
        'Discard these artifacts and rebuild from one commit.',
      );
    }
    return {...changes, ...current.changes};
  }
}

typedef ResolvedVersion = ({String version, PackageSource source, String? tag});

/// A tagged commit releases as its tag; any other build is a nightly of the
/// pubspec version, dated by its commit so a rebuild keeps the same name.
Future<ResolvedVersion> resolveVersion(String root, {String? tag}) async {
  final source = await PackageSource.read(root);
  final line = detectReleaseLine(root);
  tag ??= _tagFromEnvironment() ?? await _tagAtCommit(root, source.commit);
  if (tag != null) {
    final version = releaseVersionOfTag(tag);
    if (isRsReleaseVersion(version) != (line == ReleaseLine.rs)) {
      throw PackageError(
        'tag $tag does not name the ${line.name} line, and both lines '
        'publish under the same file names',
      );
    }
    return (version: version, source: source, tag: tag);
  }
  final seconds = await capture('git', [
    'show',
    '-s',
    '--format=%ct',
    source.commit,
  ], workingDirectory: root);
  final date = DateTime.fromMillisecondsSinceEpoch(
    int.parse(seconds) * 1000,
    isUtc: true,
  );
  final base = pubspecVersionOf(root).split('+').first;
  return (
    version: nightlyReleaseVersion(line, base, date, source.commit),
    source: source,
    tag: null,
  );
}

String? _tagFromEnvironment() {
  final env = Platform.environment;
  if (env['GITHUB_REF_TYPE'] == 'tag') return env['GITHUB_REF_NAME'];
  return null;
}

Future<String?> _tagAtCommit(String root, String commit) async {
  final tags = await capture('git', [
    'tag',
    '--points-at',
    commit,
    '--list',
    'v*',
    '--sort=-v:refname',
  ], workingDirectory: root);
  return tags.isEmpty ? null : tags.split('\n').first.trim();
}
