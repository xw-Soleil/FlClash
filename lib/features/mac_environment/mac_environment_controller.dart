import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:collection/collection.dart';
import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/common/file.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:path/path.dart' as p;

export 'browser_language_verifier.dart' show BrowserLanguageVerifier;

class MacEnvironmentController {
  MacEnvironmentController(String dataDir, this.adapter)
    : _file = File(p.join(dataDir, 'environment-v2.json')),
      _prefs = File(p.join(dataDir, 'environment-prefs.json')),
      _legacy = File(p.join(dataDir, 'spoof-state.json'));

  final File _file;
  final File _legacy;
  final File _prefs;
  final MacSettingsAdapter adapter;
  Future<void> _queue = Future.value();

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<Map<String, dynamic>?> _readJson(File file) async {
    try {
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } on PathNotFoundException {
      return null;
    }
  }

  Future<EnvironmentJournal> _journal() async {
    final saved = await _readJson(_file);
    if (saved != null) return EnvironmentJournal.fromJson(saved);
    final old = await _readJson(_legacy);
    if (old == null) return EnvironmentJournal();
    return EnvironmentJournal(
      legacy: true,
      original: {
        for (final key in ['timezone', 'locale'])
          if (old[key] is String && (old[key] as String).isNotEmpty)
            key: old[key],
        if (old['languages'] case final List languages
            when languages.isNotEmpty)
          'languages': languages,
        if (old['autoTimezone'] case final bool auto) 'autoTimezone': auto,
      },
    );
  }

  Future<EnvironmentGuardPrefs> readPrefs() async {
    try {
      return EnvironmentGuardPrefs.fromJson(await _readJson(_prefs) ?? {});
    } catch (_) {
      return const EnvironmentGuardPrefs();
    }
  }

  Future<void> savePrefs(EnvironmentGuardPrefs prefs) =>
      _serial(() => writeEnvironmentJson(_prefs, prefs.toJson()));

  Future<void> _save(EnvironmentJournal journal) async {
    if (journal.original.isNotEmpty) {
      await writeEnvironmentJson(_file, journal.toJson());
    } else {
      if (journal.legacy) await _legacy.safeDelete();
      await _file.safeDelete();
    }
  }

  Future<EnvironmentSnapshot> current() => _serial(() async {
    final journal = await _journal();
    final values = <String, Object?>{};
    final errors = <String, String>{};
    for (final key in {
      'timezone',
      'autoTimezone',
      'languages',
      'locale',
      'chromePolicy',
      ...journal.target.keys.where((k) => k.contains(':')),
    }) {
      try {
        values[key] = await adapter.read(key);
      } catch (error) {
        errors[key] = error.toString();
      }
    }
    return EnvironmentSnapshot(journal, values, errors);
  });

  Future<void> applyRegion(
    EnvironmentRegion region, {
    String? chromeProfile,
    ChromeLanguageMode chromeLanguageMode = ChromeLanguageMode.policy,
  }) => applyProfile(
    EnvironmentProfile.fromRegion(region),
    chromeProfile: chromeProfile,
    chromeLanguageMode: chromeLanguageMode,
  );

  Future<void> applyProfile(
    EnvironmentProfile profile, {
    String? chromeProfile,
    ChromeLanguageMode chromeLanguageMode = ChromeLanguageMode.policy,
  }) => _serial(() async {
    var timezone = profile.timezone;
    if (!await adapter.hasTimezone(timezone)) {
      final fallback = EnvironmentProfile.defaultTimezoneForCountry(
        profile.countryCode,
      );
      if (await adapter.hasTimezone(fallback)) timezone = fallback;
    }
    final region =
        EnvironmentRegion.values
            .where((r) => r.code == profile.regionCode)
            .firstOrNull ??
        EnvironmentRegion.values
            .where((r) => r.countryCode == profile.countryCode)
            .firstOrNull;
    final language = profile.language;
    final chromeLanguages = [language, language.split('-').first];
    await _change(
      {
        'autoTimezone': false,
        'timezone': timezone,
        'networkTime': false,
        'languages': [language],
        'locale': profile.locale,
        if (chromeLanguageMode == ChromeLanguageMode.policy)
          'chromePolicy': chromeLanguages
        else if (chromeProfile != null && chromeProfile.isNotEmpty)
          'chrome:$chromeProfile': chromeLanguages.join(','),
      },
      region: region,
      countryCode: profile.countryCode,
    );
  });

  Future<void> setServiceDns(String service, String rawIps) => _serial(
    () async {
      if (!(await adapter.listNetworkServices()).contains(service)) {
        throw MessageException(currentAppLocalizations.macEnvInvalid(service));
      }
      await _change({'dns:$service': parseDnsIpList(rawIps)});
    },
  );

  Future<void> enableNetworkTime() => change({'networkTime': true});

  static const _equality = DeepCollectionEquality();

  Future<void> _verify(String key, Object? expected) async {
    if (!_equality.equals(await adapter.read(key), expected)) {
      throw MessageException(currentAppLocalizations.macEnvVerifyFailed(key));
    }
  }

  Future<void> _restoreValue(String key, Object? value) async {
    if (key == 'networkTime') {
      await adapter.writeManyAndCapture({key: value});
      return;
    }
    if (_equality.equals(await adapter.read(key), value)) return;
    await adapter.preflight([key]);
    await adapter.write(key, value);
    await _verify(key, value);
  }

  Future<void> change(
    Map<String, Object?> values, {
    EnvironmentRegion? region,
  }) => _serial(() => _change(values, region: region));

  Future<void> _change(
    Map<String, Object?> values, {
    EnvironmentRegion? region,
    String? countryCode,
  }) async {
    await adapter.preflight(values.keys.toList());
    final old = await _journal();
    final before = <String, Object?>{};
    for (final key in values.keys) {
      before[key] = key == 'networkTime' ? true : await adapter.read(key);
    }
    EnvironmentJournal journal() => EnvironmentJournal(
      original: {...before, ...old.original},
      target: {...old.target, ...values},
      region: region?.code ?? (countryCode == null ? old.region : null),
      countryCode: countryCode ?? region?.countryCode ?? old.countryCode,
      legacy: old.legacy,
    );
    await _save(journal());
    final changed = Map.of(values)
      ..removeWhere(
        (key, value) =>
            key != 'networkTime' && _equality.equals(before[key], value),
      );
    final attempted = <String>[];
    Future<void> writeBatch(Map<String, Object?> batch) async {
      if (batch.isEmpty) return;
      try {
        final captured = await adapter.writeManyAndCapture(batch);
        attempted.addAll(
          batch.keys.where(
            (key) => key != 'networkTime' || captured[key] != batch[key],
          ),
        );
        if (captured.isNotEmpty) {
          before.addAll(captured);
          await _save(journal());
        }
      } on MacWriteFailure catch (error) {
        before.addAll(error.captured);
        attempted.addAll(
          error.attempted.where(
            (key) => key != 'networkTime' || error.captured.containsKey(key),
          ),
        );
        rethrow;
      }
    }

    try {
      if (changed.containsKey('networkTime')) {
        final batch = <String, Object?>{};
        for (final key in changed.keys) {
          batch[key] = changed[key];
          if (key == 'networkTime') break;
        }
        await writeBatch(batch);
        await writeBatch(
          Map.of(changed)..removeWhere((key, _) => batch.containsKey(key)),
        );
      } else {
        await writeBatch(changed);
      }
      for (final entry in changed.entries) {
        if (entry.key != 'networkTime') await _verify(entry.key, entry.value);
      }
    } catch (error) {
      final pending = {for (final key in attempted) key: before[key]};
      await _restoreBatch(pending);
      final failed = pending.keys;
      final environment = failed.contains('timezone') ? journal() : old;
      await _save(
        EnvironmentJournal(
          original: {
            ...old.original,
            for (final key in failed.where(
              (key) => !old.original.containsKey(key),
            ))
              key: before[key],
          },
          target: {...old.target, for (final k in failed) k: values[k]},
          region: environment.region,
          countryCode: environment.countryCode,
          legacy: old.legacy,
        ),
      );
      final strings = currentAppLocalizations;
      throw MessageException(
        '$error\n${failed.isEmpty ? strings.macEnvRolledBack : strings.macEnvPending(failed.join(', '))}',
      );
    }
  }

  Future<List<String>> _restoreBatch(
    Map<String, Object?> remaining, {
    Future<void> Function()? saveUserProgress,
  }) async {
    final errors = <String>[];
    final adminKeys = [
      ...remaining.keys.where((key) => key.startsWith('dns:')),
      for (final key in ['timezone', 'networkTime', 'autoTimezone'])
        if (remaining.containsKey(key)) key,
    ];
    final userKeys = remaining.keys
        .where((key) => !adminKeys.contains(key))
        .toList()
        .reversed;
    for (final key in userKeys) {
      try {
        await _restoreValue(key, remaining[key]);
      } catch (error) {
        errors.add('$key — $error');
        continue;
      }
      remaining.remove(key);
      await saveUserProgress?.call();
    }

    final batch = <String, Object?>{};
    for (final key in adminKeys) {
      if (key == 'autoTimezone' &&
          remaining.containsKey('timezone') &&
          !batch.containsKey('timezone')) {
        errors.add(
          '$key — ${currentAppLocalizations.macEnvPending('timezone')}',
        );
        continue;
      }
      final value = remaining[key];
      try {
        if (key != 'networkTime' &&
            _equality.equals(await adapter.read(key), value)) {
          remaining.remove(key);
        } else {
          batch[key] = value;
        }
      } catch (error) {
        errors.add('$key — $error');
      }
    }
    if (batch.isEmpty) return errors;
    Object? batchError;
    try {
      await adapter.preflight(batch.keys.toList());
      await adapter.writeManyAndCapture(batch);
    } catch (error) {
      batchError = error;
    }
    for (final entry in batch.entries) {
      final key = entry.key;
      if (batchError != null && key == 'networkTime') {
        errors.add('$key — $batchError');
        continue;
      }
      try {
        if (batchError != null &&
            key == 'autoTimezone' &&
            remaining.containsKey('timezone')) {
          throw MessageException(
            currentAppLocalizations.macEnvPending('timezone'),
          );
        }
        if (key != 'networkTime') await _verify(key, entry.value);
        remaining.remove(key);
      } catch (error) {
        errors.add('$key — ${batchError ?? error}');
      }
    }
    return errors;
  }

  Future<void> restore({String? exactKey}) => _serial(() async {
    await adapter.preflight([]);
    final journal = await _journal();
    final remaining = Map.of(journal.original);
    Future<void> save() {
      final target = Map.of(journal.target)
        ..removeWhere(
          (key, _) =>
              journal.original.containsKey(key) && !remaining.containsKey(key),
        );
      return _save(
        EnvironmentJournal(
          original: remaining,
          target: target,
          region: target.containsKey('timezone') ? journal.region : null,
          countryCode: target.containsKey('timezone')
              ? journal.countryCode
              : null,
          legacy: journal.legacy,
        ),
      );
    }

    if (remaining.isEmpty) return _save(journal);
    if (exactKey != null) {
      if (!remaining.containsKey(exactKey)) return;
      try {
        if (exactKey == 'autoTimezone' && remaining.containsKey('timezone')) {
          throw MessageException(
            currentAppLocalizations.macEnvPending('timezone'),
          );
        }
        await _restoreValue(exactKey, remaining[exactKey]);
      } catch (error) {
        throw MessageException('$exactKey — $error');
      }
      remaining.remove(exactKey);
      return save();
    }
    final errors = await _restoreBatch(remaining, saveUserProgress: save);
    await save();
    if (errors.isNotEmpty) throw MessageException(errors.join('\n'));
  });
}
