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

class _ExternalChange implements Exception {
  const _ExternalChange();
}

class MacEnvironmentController {
  MacEnvironmentController(String dataDir, this.adapter)
    : _file = File(p.join(dataDir, 'environment-v2.json')),
      _guardMarker = File(p.join(dataDir, 'environment-guard.active')),
      _prefs = File(p.join(dataDir, 'environment-prefs.json'));

  final File _file;
  final File _guardMarker;
  final File _prefs;
  final MacSettingsAdapter adapter;
  Future<void> _queue = Future.value();
  Future<bool> _markerQueue = Future.value(false);

  static const _equality = DeepCollectionEquality();
  static const _adminKeys = ['timezone', 'networkTime', 'autoTimezone'];

  // A journal written while applying still turned network time off holds it;
  // reading it back takes an administrator, so it is only ever written.
  static bool _writeOnly(String key) => key == 'networkTime';

  Future<T> _serial<T>(Future<T> Function() action) {
    final result = _queue.then((_) => action());
    _queue = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  /// Returns true only when a previous marker was consumed.
  Future<bool> setGuardRunning(bool running) {
    return _markerQueue = _markerQueue.then((_) async {
      try {
        if (running) {
          await _guardMarker.create(exclusive: true);
          return false;
        }
        final type = await FileSystemEntity.type(
          _guardMarker.path,
          followLinks: false,
        );
        if (type != FileSystemEntityType.file ||
            await _guardMarker.length() != 0) {
          return false;
        }
        await _guardMarker.delete();
        return true;
      } on FileSystemException {
        return false;
      }
    });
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
    return saved == null
        ? EnvironmentJournal()
        : EnvironmentJournal.fromJson(saved);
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

  Future<void> _save(EnvironmentJournal journal) => journal.original.isEmpty
      ? _file.safeDelete()
      : writeEnvironmentJson(_file, journal.toJson());

  /// The first zone the guard moves the system away from is the user's own.
  Future<void> _rememberHome(Object? zone) async {
    final prefs = await readPrefs();
    if (prefs.homeTimezone != null || zone is! String) return;
    await writeEnvironmentJson(
      _prefs,
      prefs.copyWith(homeTimezone: zone).toJson(),
    );
  }

  /// What is still owed, with the time zone going back to the user's own
  /// rather than to whatever the system held when the guard changed it.
  Future<Map<String, Object?>> _owed(EnvironmentJournal journal) async {
    final remaining = Map.of(journal.original);
    final home = (await readPrefs()).homeTimezone;
    if (home != null && remaining.containsKey('timezone')) {
      remaining['timezone'] = home;
    }
    return remaining;
  }

  Future<EnvironmentSnapshot> current({String? chromeProfile}) =>
      _serial(() async {
        final journal = await _journal();
        final values = <String, Object?>{};
        final errors = <String, String>{};
        for (final key in {
          'timezone',
          'autoTimezone',
          'languages',
          'locale',
          'chromePolicy',
          if (chromeProfile != null) 'chrome:$chromeProfile',
          ...journal.target.keys.where((k) => k.contains(':')),
        }) {
          try {
            if (key == 'chromePolicy') {
              final managed = await adapter.managedChromeLanguages();
              if (managed != null) {
                values['chromeManaged'] = true;
                values[key] = managed;
                continue;
              }
            }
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
    final journal = await _journal();
    await _rememberHome(
      journal.original['timezone'] ?? await adapter.read('timezone'),
    );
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
    final managed = await adapter.managedChromeLanguages() != null;
    final chromeLanguages = profile.chromeLanguages;
    final releasePolicy =
        !managed &&
        chromeLanguageMode == ChromeLanguageMode.profile &&
        journal.original.containsKey('chromePolicy') &&
        _equality.equals(
          await adapter.read('chromePolicy'),
          journal.target['chromePolicy'],
        );
    await _change(
      {
        'autoTimezone': false,
        'timezone': timezone,
        'languages': [language],
        'locale': profile.locale,
        if (releasePolicy) 'chromePolicy': journal.original['chromePolicy'],
        if (!managed && chromeLanguageMode == ChromeLanguageMode.policy)
          'chromePolicy': chromeLanguages,
        if (!managed &&
            chromeLanguageMode == ChromeLanguageMode.profile &&
            chromeProfile != null &&
            chromeProfile.isNotEmpty)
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

  Future<void> _verify(String key, Object? expected) async {
    if (!_equality.equals(await adapter.read(key), expected)) {
      throw MessageException(currentAppLocalizations.macEnvVerifyFailed(key));
    }
  }

  Future<bool> _needsRestore(
    String key,
    Object? value,
    Map<String, Object?> target,
  ) async {
    if (_writeOnly(key)) return true;
    final current = await adapter.read(key);
    if (_equality.equals(current, value)) return false;
    if (!target.containsKey(key) || !_equality.equals(current, target[key])) {
      throw const _ExternalChange();
    }
    return true;
  }

  Future<void> _restoreValue(
    String key,
    Object? value,
    Map<String, Object?> target,
  ) async {
    if (!await _needsRestore(key, value, target)) return;
    if (_writeOnly(key)) return adapter.write(key, value);
    await adapter.preflight([key]);
    await adapter.write(key, value);
    await _verify(key, value);
  }

  Future<void> _change(
    Map<String, Object?> values, {
    EnvironmentRegion? region,
    String? countryCode,
  }) async {
    final old = await _journal();
    final before = <String, Object?>{
      for (final key in values.keys) key: await adapter.read(key),
    };
    final priorLanguages = before['languages'];
    if (priorLanguages is List &&
        priorLanguages.isNotEmpty &&
        priorLanguages.first == (values['languages'] as List).first) {
      values['languages'] = priorLanguages;
    }
    final changed = Map.of(values)
      ..removeWhere((key, value) => _equality.equals(before[key], value));
    await adapter.preflight(changed.keys.toList());
    final original = Map.of(old.original);
    for (final entry in before.entries) {
      final key = entry.key;
      if (old.target.containsKey(key) &&
          !_equality.equals(old.target[key], entry.value)) {
        original.remove(key);
      }
      if (!_equality.equals(entry.value, values[key])) {
        original.putIfAbsent(key, () => entry.value);
      }
    }
    final next = EnvironmentJournal(
      original: original,
      target: {...old.target, ...values},
      region: region?.code ?? (countryCode == null ? old.region : null),
      countryCode: countryCode ?? region?.countryCode ?? old.countryCode,
    );
    await _save(next);
    var attempted = changed.keys.toList();
    try {
      try {
        await adapter.writeMany(changed);
      } on MacWriteFailure catch (error) {
        attempted = error.attempted;
        rethrow;
      }
      for (final entry in changed.entries) {
        await _verify(entry.key, entry.value);
      }
    } catch (error) {
      final pending = {for (final key in attempted) key: before[key]};
      await _restoreBatch(pending, values);
      final failed = pending.keys;
      final environment = failed.contains('timezone') ? next : old;
      await _save(
        EnvironmentJournal(
          original: {
            ...old.original,
            for (final key in failed) key: original[key],
          },
          target: {...old.target, for (final k in failed) k: values[k]},
          region: environment.region,
          countryCode: environment.countryCode,
        ),
      );
      final strings = currentAppLocalizations;
      throw MessageException(
        '$error\n${failed.isEmpty ? strings.macEnvRolledBack : strings.macEnvPending(failed.join(', '))}',
      );
    }
  }

  static List<String> _privilegedKeys(Map<String, Object?> remaining) => [
    ...remaining.keys.where((key) => key.startsWith('dns:')),
    ..._adminKeys.where(remaining.containsKey),
  ];

  /// Each `_restore*` removes from [remaining] the keys it put back; what is
  /// left in the map is still owed.
  Future<List<String>> _restoreUserKeys(
    Map<String, Object?> remaining,
    Map<String, Object?> target, {
    Future<void> Function()? saveProgress,
  }) async {
    final errors = <String>[];
    final privileged = _privilegedKeys(remaining);
    final userKeys = remaining.keys
        .where((key) => !privileged.contains(key))
        .toList()
        .reversed;
    for (final key in userKeys) {
      try {
        await _restoreValue(key, remaining[key], target);
      } on _ExternalChange {
        errors.add(currentAppLocalizations.macEnvPreserved(key));
      } catch (error) {
        errors.add('$key — $error');
        continue;
      }
      remaining.remove(key);
      await saveProgress?.call();
    }
    return errors;
  }

  /// Privileged values already in place leave [remaining] without a write.
  Future<Map<String, Object?>> _privilegedBatch(
    Map<String, Object?> remaining,
    List<String> errors,
    Map<String, Object?> target, {
    bool settleOnly = false,
  }) async {
    final batch = <String, Object?>{};
    for (final key in _privilegedKeys(remaining)) {
      if (!remaining.containsKey(key)) continue;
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
        if (await _needsRestore(key, value, target)) {
          batch[key] = value;
        } else {
          remaining.remove(key);
        }
      } on _ExternalChange {
        if (settleOnly) continue;
        remaining.remove(key);
        if (key == 'timezone') remaining.remove('autoTimezone');
        errors.add(currentAppLocalizations.macEnvPreserved(key));
      } catch (error) {
        errors.add('$key — $error');
      }
    }
    return batch;
  }

  Future<List<String>> _restoreBatch(
    Map<String, Object?> remaining,
    Map<String, Object?> target, {
    Future<void> Function()? saveUserProgress,
  }) async {
    final errors = await _restoreUserKeys(
      remaining,
      target,
      saveProgress: saveUserProgress,
    );
    final batch = await _privilegedBatch(remaining, errors, target);
    if (batch.isEmpty) return errors;
    Object? batchError;
    try {
      await adapter.preflight(batch.keys.toList());
      await adapter.writeMany(batch);
    } catch (error) {
      batchError = error;
    }
    for (final entry in batch.entries) {
      final key = entry.key;
      final unverifiable =
          _writeOnly(key) ||
          (key == 'autoTimezone' && remaining.containsKey('timezone'));
      if (batchError != null && unverifiable) {
        errors.add('$key — $batchError');
        continue;
      }
      try {
        if (!_writeOnly(key)) await _verify(key, entry.value);
        remaining.remove(key);
      } catch (error) {
        errors.add('$key — ${batchError ?? error}');
      }
    }
    return errors;
  }

  Future<void> _saveRemaining(
    EnvironmentJournal journal,
    Map<String, Object?> remaining,
  ) {
    final target = Map.of(journal.target)
      ..removeWhere(
        (key, _) =>
            journal.original.containsKey(key) && !remaining.containsKey(key),
      );
    if (remaining.keys.every((key) => key.startsWith('dns:'))) {
      target.removeWhere((key, _) => !key.startsWith('dns:'));
    }
    final applied = target.containsKey('timezone');
    return _save(
      EnvironmentJournal(
        original: remaining,
        target: target,
        region: applied ? journal.region : null,
        countryCode: applied ? journal.countryCode : null,
      ),
    );
  }

  /// A launch finds in the journal what the prompt left at the last exit
  /// has since put back. This drops it without writing anything.
  Future<void> settle() => _serial(() async {
    final journal = await _journal();
    await _rememberHome(journal.original['timezone']);
    final remaining = await _owed(journal);
    if (remaining.isEmpty) return;
    await _privilegedBatch(remaining, [], journal.target, settleOnly: true);
    await _saveRemaining(journal, remaining);
  });

  Future<void> restore({String? exactKey}) => _serial(() async {
    await adapter.preflight([]);
    final journal = await _journal();
    final remaining = await _owed(journal);
    Future<void> save() => _saveRemaining(journal, remaining);

    if (remaining.isEmpty) return _save(journal);
    if (exactKey != null) {
      if (!remaining.containsKey(exactKey)) return;
      try {
        if (exactKey == 'autoTimezone' && remaining.containsKey('timezone')) {
          throw MessageException(
            currentAppLocalizations.macEnvPending('timezone'),
          );
        }
        await _restoreValue(exactKey, remaining[exactKey], journal.target);
      } on _ExternalChange {
        remaining.remove(exactKey);
        if (exactKey == 'timezone') remaining.remove('autoTimezone');
        await save();
        throw MessageException(
          currentAppLocalizations.macEnvPreserved(exactKey),
        );
      } catch (error) {
        throw MessageException('$exactKey — $error');
      }
      remaining.remove(exactKey);
      return save();
    }
    final errors = await _restoreBatch(
      remaining,
      journal.target,
      saveUserProgress: save,
    );
    await save();
    if (errors.isNotEmpty) throw MessageException(errors.join('\n'));
  });

  /// The privileged values stay in the journal: the prompt that restores
  /// them outlives the app, so only a later [restore] can see they are back.
  Future<void> restoreOnExit() => _serial(() async {
    await adapter.preflight([]);
    final journal = await _journal();
    final remaining = await _owed(journal);
    if (remaining.isEmpty) return;
    await _restoreUserKeys(
      remaining,
      journal.target,
      saveProgress: () => _saveRemaining(journal, remaining),
    );
    final batch = await _privilegedBatch(remaining, [], journal.target);
    await _saveRemaining(journal, remaining);
    if (batch.isNotEmpty) await adapter.writeManyDetached(batch);
  });
}
