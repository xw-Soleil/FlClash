import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

class _LockedChromeMac extends MemoryMac {
  bool locked = false;

  @override
  Future<void> preflight(List<String> keys) async {
    if (locked && keys.any((key) => key.startsWith('chrome:'))) {
      throw StateError('Chrome is running');
    }
  }
}

void main() {
  final messageError = throwsA(isA<MessageException>());

  test('guard marker writes stay ordered and contain no settings', () async {
    final f = Fixture();
    final mark = f.controller.setGuardRunning;
    expect(await Future.wait([mark(true), mark(false), mark(true)]), [
      false,
      true,
      false,
    ]);
    expect(f.guardMarker.lengthSync(), 0);
    expect(await mark(false), isTrue);
    expect(await mark(false), isFalse);
    expect(f.guardMarker.existsSync(), isFalse);
  });

  test('guard marker leaves unexpected files and directories alone', () async {
    final f = Fixture();
    final mark = f.controller.setGuardRunning;
    final file = f.guardMarker..writeAsStringSync('keep');
    await mark(true);
    expect(await mark(false), isFalse);
    expect(file.readAsStringSync(), 'keep');
    file.deleteSync();
    final folder = Directory(file.path)..createSync();
    await mark(true);
    expect(await mark(false), isFalse);
    expect(folder.existsSync(), isTrue);
  });

  test('guard marker never follows a symbolic link', () async {
    final f = Fixture();
    final link = Link(f.guardMarker.path)..createSync(f.journal.path);
    await f.controller.setGuardRunning(true);
    expect(f.journal.existsSync(), isFalse);
    f.journal.createSync();
    expect(await f.controller.setGuardRunning(false), isFalse);
    expect(link.existsSync(), isTrue);
    expect(f.journal.existsSync(), isTrue);
  }, skip: Platform.isWindows);

  test(
    'guard prefs are private, survive restart and tolerate corrupt or future values',
    () async {
      final fixture = Fixture();
      final file = File('${fixture.dir.path}/environment-prefs.json');
      final defaults = const EnvironmentGuardPrefs().toJson();
      expect((await fixture.controller.readPrefs()).toJson(), defaults);
      expect(file.existsSync(), false);
      for (final raw in [
        '{',
        '[]',
        '{"chromeLanguageMode":"next","enabled":"broken"}',
      ]) {
        file.writeAsStringSync(raw);
        expect((await fixture.controller.readPrefs()).toJson(), defaults);
        expect(file.readAsStringSync(), raw);
      }
      final prefs = const EnvironmentGuardPrefs().copyWith(
        enabled: true,
        chromeLanguageMode: ChromeLanguageMode.profile,
      );
      await fixture.controller.savePrefs(prefs);
      expect(file.statSync().mode & 0x1ff, 0x180);
      expect(
        (await MacEnvironmentController(
          fixture.dir.path,
          fixture.mac,
        ).readPrefs()).toJson(),
        prefs.toJson(),
      );
    },
  );

  test(
    'profiles preserve city zones, clear stale presets and fall back to installed country zones',
    () async {
      final f = Fixture();
      final us = EnvironmentProfile.fromExitGeo(
        ip: '192.0.2.1',
        countryCode: 'US',
        timezone: 'America/New_York',
      );
      await f.controller.applyProfile(us);
      var current = await f.controller.current();
      expect(current.targetRegion, EnvironmentRegion.us);
      expect(current.targetTimezone, 'America/New_York');
      expect(current.currentTimezone, current.targetTimezone);
      expect(current.targetLanguage, 'en-US');
      expect(current.currentLanguage, current.targetLanguage);
      expect(current.timezoneCheck('Europe/Paris').matches, false);
      final ca = EnvironmentProfile.fromExitGeo(
        ip: '192.0.2.2',
        countryCode: 'CA',
        timezone: 'America/Unavailable',
      );
      f.mac.missingZones.add(ca.timezone);
      await f.controller.applyProfile(ca);
      current = await f.controller.current();
      expect(current.targetRegion, isNull);
      expect(current.journal.countryCode, 'CA');
      expect(current.exitCheck('ca').matches, true);
      expect(current.currentTimezone, 'America/Toronto');
      expect(f.mac.values['locale'], 'en_CA');
      await f.controller.restore(exactKey: 'timezone');
      expect((await f.controller.current()).targetCountryCode, isNull);
    },
  );

  test(
    'an older journal still derives its country, timezone and language from its preset',
    () {
      final journal = EnvironmentJournal.fromJson({
        'original': <String, dynamic>{},
        'target': <String, dynamic>{},
        'region': 'UK',
      });
      final snapshot = EnvironmentSnapshot(journal, {}, {});
      expect(journal.countryCode, isNull);
      expect(snapshot.targetCountryCode, 'GB');
      expect(snapshot.targetTimezone, 'Europe/London');
      expect(snapshot.targetLanguage, 'en-US');
      expect(snapshot.currentLanguage, isNull);
    },
  );

  test(
    'a user setting failure rolls back all changed admin settings in one batch',
    () async {
      final f = Fixture();
      final original = Map.of(f.mac.values);
      f.mac.onWrite = (key, value) {
        if (key == 'locale') throw StateError('failed locale');
        return value;
      };
      await expectLater(
        f.controller.applyRegion(EnvironmentRegion.jp),
        messageError,
      );
      expect(f.mac.batches.last, ['timezone', 'autoTimezone']);
      expect(f.mac.batches, hasLength(2));
      expect(f.mac.values, original);
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'unreadable timezone defers automatic timezone while independent keys restore',
    () async {
      final f = Fixture();
      await f.controller.applyRegion(EnvironmentRegion.jp);
      f.mac.unreadable = 'timezone';
      await expectLater(
        f.controller.restore(),
        throwsA(
          predicate(
            (e) =>
                e.toString().contains('timezone —') &&
                e.toString().contains('autoTimezone —'),
          ),
        ),
      );
      final snapshot = await f.controller.current();
      expect(
        snapshot.journal.original.keys,
        unorderedEquals(['timezone', 'autoTimezone']),
      );
      expect(snapshot.targetCountryCode, 'JP');
      expect(f.mac.batches, hasLength(1));
      expect(f.mac.values['autoTimezone'], false);
      f.mac.unreadable = null;
      await f.controller.restore();
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'a silent timezone write failure cannot re-enable automatic timezone',
    () async {
      final f = Fixture();
      await f.controller.applyRegion(EnvironmentRegion.jp);
      f.mac.onWrite = (key, value) =>
          key == 'timezone' ? f.mac.values[key] : value;
      await expectLater(f.controller.restore(), messageError);
      expect(f.mac.values['autoTimezone'], false);
      final remaining = (await f.controller.current()).journal.original;
      expect(remaining.keys, unorderedEquals(['timezone', 'autoTimezone']));
    },
  );

  test('applying leaves network time alone', () async {
    final f = Fixture();
    await f.controller.applyRegion(EnvironmentRegion.jp);
    expect(f.mac.writes, isNot(contains('networkTime')));
    expect(
      (await f.controller.current()).journal.target.keys,
      isNot(contains('networkTime')),
    );
  });

  test(
    'a journal that still holds network time writes it back without reading; '
    'after partial batch execution only provably restored keys leave the journal',
    () async {
      final f = Fixture();
      await f.controller.applyRegion(EnvironmentRegion.jp);
      await f.controller.setServiceDns('Wi-Fi', '1.1.1.1');
      final saved =
          jsonDecode(f.journal.readAsStringSync()) as Map<String, dynamic>;
      (saved['original'] as Map)['networkTime'] = true;
      (saved['target'] as Map)['networkTime'] = false;
      f.journal.writeAsStringSync(jsonEncode(saved));
      f.mac.unreadable = 'networkTime';
      f.mac.onWrite = (key, value) {
        if (key == 'networkTime') throw StateError('time server unavailable');
        return value;
      };
      await expectLater(f.controller.restore(), messageError);
      final snapshot = await f.controller.current();
      expect(snapshot.journal.original, {
        'networkTime': true,
        'autoTimezone': true,
      });
      expect(snapshot.journal.target, {
        'networkTime': false,
        'autoTimezone': false,
      });
      expect(snapshot.targetCountryCode, isNull);
      expect(snapshot.targetRegion, isNull);
      expect(f.mac.values['timezone'], 'Europe/Paris');
      f.mac.onWrite = null;
      await f.controller.restore();
      expect(f.mac.values['networkTime'], true);
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'exit restores the user settings at once and hands the privileged ones to a '
    'prompt; a later restore finds them back without asking again',
    () async {
      final f = Fixture();
      await f.controller.restoreOnExit();
      expect(f.mac.detached, isEmpty);
      final initial = Map.of(f.mac.values);
      await f.controller.applyRegion(EnvironmentRegion.jp);
      f.mac.batches.clear();
      await f.controller.restoreOnExit();
      expect(f.mac.values['languages'], initial['languages']);
      expect(f.mac.values['locale'], initial['locale']);
      expect(f.mac.values['chromePolicy'], initial['chromePolicy']);
      expect(f.mac.values['timezone'], 'Asia/Tokyo');
      expect(f.mac.batches, isEmpty);
      expect(f.mac.detached.single, {
        'timezone': 'Europe/Paris',
        'autoTimezone': true,
      });
      expect(f.mac.detached.single.keys.first, 'timezone');
      expect(
        (await f.controller.current()).journal.original.keys,
        unorderedEquals(['timezone', 'autoTimezone']),
      );
      f.mac.values.addAll(f.mac.detached.single);
      await f.controller.restore();
      expect(f.mac.batches, isEmpty);
      expect(f.mac.values, initial);
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'the first zone the guard leaves is pinned as the local one; a restore, an '
    'exit and a launch all go back to it, whatever the journal recorded',
    () async {
      final f = Fixture();
      Future<String?> home() async =>
          (await f.controller.readPrefs()).homeTimezone;
      await f.controller.settle();
      expect(await home(), isNull);
      expect(f.mac.writes, isEmpty);

      await f.controller.applyRegion(EnvironmentRegion.jp);
      expect(await home(), 'Europe/Paris');
      await f.controller.restore();
      expect(f.mac.values['timezone'], 'Europe/Paris');

      f.mac.values['timezone'] = 'America/Los_Angeles';
      await f.controller.applyRegion(EnvironmentRegion.jp);
      expect(
        (await f.controller.current()).journal.original['timezone'],
        'America/Los_Angeles',
      );
      expect(await home(), 'Europe/Paris');
      await f.controller.restoreOnExit();
      expect(f.mac.detached.single['timezone'], 'Europe/Paris');

      final writes = f.mac.writes.length;
      await f.controller.settle();
      expect(f.journal.existsSync(), true);
      f.mac.values.addAll(f.mac.detached.single);
      await f.controller.settle();
      expect(f.journal.existsSync(), false);
      expect(f.mac.writes, hasLength(writes));

      await f.controller.applyRegion(EnvironmentRegion.jp);
      await f.controller.savePrefs(
        (await f.controller.readPrefs()).copyWith(
          homeTimezone: 'Asia/Shanghai',
        ),
      );
      await f.controller.restore();
      expect(f.mac.values['timezone'], 'Asia/Shanghai');
      expect(f.journal.existsSync(), false);

      const kept = EnvironmentGuardPrefs(homeTimezone: 'Asia/Shanghai');
      expect(
        EnvironmentGuardPrefs.fromJson(kept.toJson()).homeTimezone,
        'Asia/Shanghai',
      );
      expect(
        EnvironmentGuardPrefs.fromJson(const {
          'homeTimezone': '../etc',
        }).homeTimezone,
        isNull,
      );
    },
  );

  test(
    'policy restores its exact first original after a later apply or failure',
    () async {
      final fixture = Fixture();
      fixture.mac.values['chromePolicy'] = ['fr', 'de'];
      await fixture.controller.applyRegion(
        EnvironmentRegion.hk,
        chromeProfile: 'Default',
      );
      expect(fixture.mac.values['chromePolicy'], ['en-US', 'en']);
      expect(fixture.mac.values['chrome:Default'], isNull);
      fixture.mac.onWrite = (key, value) {
        if (key == 'locale' && value == 'en_JP') throw StateError('denied');
        return value;
      };
      await expectLater(
        fixture.controller.applyRegion(EnvironmentRegion.jp),
        messageError,
      );
      expect(
        (await fixture.controller.current()).journal.original['chromePolicy'],
        ['fr', 'de'],
      );
      fixture.mac.onWrite = null;
      await fixture.controller.restore();
      expect(fixture.mac.values['chromePolicy'], ['fr', 'de']);
    },
  );

  test(
    'switching exits with English Chrome open changes only zone and format',
    () async {
      final f = Fixture();
      final mac = _LockedChromeMac();
      final controller = MacEnvironmentController(f.dir.path, mac);
      final original = Map.of(mac.values);
      Future<void> apply(EnvironmentRegion region) => controller.applyRegion(
        region,
        chromeProfile: 'Default',
        chromeLanguageMode: ChromeLanguageMode.profile,
      );
      mac.locked = true;
      await expectLater(apply(EnvironmentRegion.us), throwsStateError);
      expect(mac.writes, isEmpty);
      expect(f.journal.existsSync(), isFalse);
      mac.locked = false;
      await apply(EnvironmentRegion.us);
      mac.locked = true;
      for (final region in [EnvironmentRegion.ae, EnvironmentRegion.jp]) {
        mac.writes.clear();
        await apply(region);
        expect(mac.writes, ['timezone', 'locale']);
        expect(mac.values['timezone'], region.timezone);
        expect(mac.values['locale'], region.locale);
        expect(mac.values['languages'], ['en-US']);
        expect(mac.values['chrome:Default'], 'en-US,en');
      }
      mac.locked = false;
      await controller.restore();
      expect(mac.values, original);
    },
  );

  test(
    'upgrading a previous language target preserves the original settings',
    () async {
      final f = Fixture();
      f.mac.values['languages'] = ['zh-Hans-CN', 'en'];
      final original = Map.of(f.mac.values);
      final previous = {
        'languages': ['ar-AE'],
        'locale': 'ar_AE',
        'timezone': 'Asia/Dubai',
        'autoTimezone': false,
        'chromePolicy': ['ar-AE', 'ar'],
      };
      f.mac.values.addAll(previous);
      f.journal.writeAsStringSync(
        jsonEncode(
          EnvironmentJournal(
            original: {for (final key in previous.keys) key: original[key]},
            target: previous,
            countryCode: 'AE',
          ).toJson(),
        ),
      );
      expect((await f.controller.current()).targetLanguage, 'ar-AE');
      await f.controller.applyRegion(EnvironmentRegion.ae);
      final snapshot = await f.controller.current();
      expect(snapshot.originalAppLanguage, 'zh');
      expect(snapshot.values['locale'], 'en_AE');
      expect(snapshot.currentLanguage, 'en-US');
      expect(snapshot.values['chromePolicy'], ['en-US', 'en']);
      f.mac.values['languages'] = ['ja-JP'];
      expect((await f.controller.current()).originalAppLanguage, isNull);
      f.mac.values['languages'] = ['en-US'];
      await f.controller.restore();
      expect(f.mac.values, original);
      expect((await f.controller.current()).originalAppLanguage, isNull);
    },
  );

  test('eight distinct presets, including the ISO country code for the UK', () {
    expect(EnvironmentRegion.values.map((r) => r.code), [
      'US',
      'JP',
      'HK',
      'TW',
      'SG',
      'UK',
      'DE',
      'AE',
    ]);
    expect(
      EnvironmentRegion.values
          .map((r) => r.label(currentAppLocalizations))
          .toSet(),
      hasLength(8),
    );
    expect(EnvironmentRegion.uk.countryCode, 'GB');
    for (final region in EnvironmentRegion.values) {
      final profile = EnvironmentProfile.fromRegion(region);
      expect(profile.language, 'en-US');
      expect(profile.chromeLanguages, ['en-US', 'en']);
      expect(profile.locale, 'en_${region.countryCode}');
    }
  });

  test(
    'validates all raw entries before deduplicating and preserves order',
    () {
      expect(parseDnsIpList('1.1.1.1，::1,\n1.1.1.1'), ['1.1.1.1', '::1']);
      expect(parseDnsIpList(' , '), isEmpty);
      for (final raw in [
        '-x',
        '1.2.3.999',
        '1.2.3.4,host',
        List.filled(13, '::1').join(','),
      ]) {
        expect(() => parseDnsIpList(raw), messageError);
      }
    },
  );

  test(
    'journal freezes mutable collections and round-trips null originals',
    () {
      final list = ['en'];
      final map = <String, Object?>{'languages': list, 'autoTimezone': null};
      final journal = EnvironmentJournal(
        original: map,
        target: {'autoTimezone': false},
        region: 'UK',
      );
      list.clear();
      map.clear();
      final copy = EnvironmentJournal.fromJson(
        jsonDecode(jsonEncode(journal.toJson())) as Map<String, dynamic>,
      );
      expect(copy.original, {
        'languages': ['en'],
        'autoTimezone': null,
      });
      expect(
        () => (copy.original['languages'] as List).clear(),
        throwsUnsupportedError,
      );
      expect(copy.toJson(), journal.toJson());
      expect(() => EnvironmentJournal(original: {'bad': 42}), messageError);
    },
  );

  test(
    'serializes region switches and restores first values after restarting',
    () async {
      final f = Fixture();
      final initial = Map.of(f.mac.values);
      await Future.wait([
        f.controller.applyRegion(
          EnvironmentRegion.jp,
          chromeLanguageMode: ChromeLanguageMode.profile,
          chromeProfile: 'Default',
        ),
        f.controller.applyRegion(
          EnvironmentRegion.uk,
          chromeLanguageMode: ChromeLanguageMode.profile,
          chromeProfile: 'Default',
        ),
      ]);
      final snapshot = await f.controller.current();
      expect(snapshot.targetRegion, EnvironmentRegion.uk);
      expect(snapshot.exitCheck('gb').matches, true);
      expect(snapshot.exitCheck('DE').matches, false);
      expect(snapshot.exitCheck(null).matches, isNull);
      expect(snapshot.exitCheck('').matches, isNull);
      expect(f.mac.values['timezone'], 'Europe/London');
      expect(f.mac.values['chrome:Default'], 'en-US,en');
      f.mac.writes.clear();
      await MacEnvironmentController(f.dir.path, f.mac).restore();
      expect(
        f.mac.writes.indexOf('timezone'),
        lessThan(f.mac.writes.indexOf('autoTimezone')),
      );
      expect(f.journal.existsSync(), false);
      expect(f.mac.values, initial);
    },
  );

  test('restore keeps newer language, time zone and network changes', () async {
    final f = Fixture();
    await f.controller.applyRegion(EnvironmentRegion.jp);
    await f.controller.setServiceDns('USB', '10.1.1.1');
    f.mac.values.addAll({
      'timezone': 'Asia/Seoul',
      'languages': ['it'],
      'chromePolicy': ['it-IT'],
      'dns:USB': ['10.2.2.2'],
    });
    f.mac.writes.clear();
    await expectLater(
      f.controller.restore(),
      throwsA(
        predicate(
          (e) =>
              e.toString().contains('Kept a newer change to dns:USB') &&
              e.toString().contains('chromePolicy'),
        ),
      ),
    );
    expect(f.mac.writes, ['locale']);
    expect(f.mac.values['timezone'], 'Asia/Seoul');
    expect(f.mac.values['autoTimezone'], false);
    expect(f.mac.values['dns:USB'], ['10.2.2.2']);
    expect(f.journal.existsSync(), false);
  });

  test(
    'exit and single service restore do not undo network handover',
    () async {
      final f = Fixture();
      await f.controller.setServiceDns('USB', '10.1.1.1');
      f.mac.values['dns:USB'] = ['10.2.2.2'];
      await expectLater(
        f.controller.restore(exactKey: 'dns:USB'),
        messageError,
      );
      expect(f.journal.existsSync(), false);
      await f.controller.setServiceDns('USB', '10.1.1.1');
      f.mac.values['dns:USB'] = ['10.3.3.3'];
      await f.controller.restoreOnExit();
      expect(f.mac.detached, isEmpty);
      expect(f.mac.values['dns:USB'], ['10.3.3.3']);
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'new explicit DNS request preserves the latest external baseline',
    () async {
      final f = Fixture();
      await f.controller.setServiceDns('USB', '10.1.1.1');
      f.mac.values['dns:USB'] = ['10.2.2.2'];
      await f.controller.setServiceDns('USB', '10.1.1.2');
      await f.controller.restore();
      expect(f.mac.values['dns:USB'], ['10.2.2.2']);
    },
  );

  test('a managed language is shown but never added to the journal', () async {
    final f = Fixture();
    f.mac.managed = ['de-DE'];
    await f.controller.applyRegion(EnvironmentRegion.jp);
    await f.controller.applyRegion(
      EnvironmentRegion.uk,
      chromeLanguageMode: ChromeLanguageMode.profile,
      chromeProfile: 'Default',
    );
    final snapshot = await f.controller.current();
    expect(snapshot.chromeManaged, true);
    expect(snapshot.values['chromePolicy'], ['de-DE']);
    expect(
      snapshot.journal.original.keys.where((key) => key.startsWith('chrome')),
      isEmpty,
    );
    expect(f.mac.writes.where((key) => key.startsWith('chrome')), isEmpty);
    expect(snapshot.currentTimezone, 'Europe/London');
  });

  test(
    'Chrome profile and user preference are checked independently',
    () async {
      final f = Fixture();
      final uk = EnvironmentProfile.fromRegion(EnvironmentRegion.uk);
      await f.controller.applyProfile(uk);
      final snapshot = await f.controller.current(chromeProfile: 'Default');
      expect(snapshot.matchesEditableSettings(uk), true);
      expect(
        snapshot.matchesEditableSettings(
          uk,
          mode: ChromeLanguageMode.profile,
          chromeProfile: 'Default',
        ),
        false,
      );
      f.mac.values['chrome:Default'] = 'en-US,en';
      f.mac.values['chromePolicy'] = ['it'];
      final changed = await f.controller.current(chromeProfile: 'Default');
      expect(changed.matchesEditableSettings(uk), false);
      expect(
        changed.matchesEditableSettings(
          uk,
          mode: ChromeLanguageMode.profile,
          chromeProfile: 'Default',
        ),
        true,
      );
    },
  );

  test(
    'switching to one profile restores the preference the app owned',
    () async {
      final f = Fixture();
      f.mac.values['languages'] = ['en-US', 'zh-Hans'];
      await f.controller.applyRegion(EnvironmentRegion.jp);
      expect(f.mac.writes, isNot(contains('languages')));
      await f.controller.applyRegion(
        EnvironmentRegion.uk,
        chromeLanguageMode: ChromeLanguageMode.profile,
        chromeProfile: 'Default',
      );
      expect(f.mac.values['chromePolicy'], isNull);
      expect(f.mac.values['chrome:Default'], 'en-US,en');
      await f.controller.restore();
      expect(f.mac.values['chrome:Default'], isNull);
      expect(f.mac.values['languages'], ['en-US', 'zh-Hans']);
    },
  );

  test(
    'a no-op never claims an externally selected DNS configuration',
    () async {
      final f = Fixture();
      await f.controller.setServiceDns('USB', '10.1.1.1');
      f.mac.values['dns:USB'] = ['10.2.2.2'];
      await f.controller.setServiceDns('USB', '10.2.2.2');
      await f.controller.restore();
      expect(f.mac.values['dns:USB'], ['10.2.2.2']);
      expect(f.journal.existsSync(), false);
    },
  );

  test('DNS can be restored independently across services', () async {
    final f = Fixture();
    await expectLater(f.controller.setServiceDns('Bogus', ''), messageError);
    await expectLater(f.controller.setServiceDns('USB', 'host'), messageError);
    expect(f.journal.existsSync(), false);
    await f.controller.setServiceDns('Wi-Fi', '::1,1.1.1.1');
    await f.controller.setServiceDns('USB', '');
    expect(f.mac.values['timezone'], 'Europe/Paris');
    await f.controller.restore(exactKey: 'dns:Wi-Fi');
    expect(f.mac.values['dns:Wi-Fi'], isEmpty);
    final snapshot = await f.controller.current();
    expect(snapshot.journal.original, {
      'dns:USB': ['10.0.0.2'],
    });
    await f.controller.restore();
    expect(f.mac.values['dns:USB'], ['10.0.0.2']);
    await f.controller.restore();
  });

  test(
    'restore waits for an earlier DNS request to validate its service',
    () async {
      final f = Fixture();
      final set = f.controller.setServiceDns('USB', '::1');
      final restore = f.controller.restore();
      await Future.wait([set, restore]);
      expect(f.mac.values['dns:USB'], ['10.0.0.2']);
      expect(f.journal.existsSync(), false);
    },
  );

  test('read failure aborts before journaling or touching the host', () async {
    final f = Fixture();
    f.mac.unreadable = 'locale';
    await expectLater(
      f.controller.applyRegion(EnvironmentRegion.sg),
      throwsStateError,
    );
    expect(f.mac.writes, isEmpty);
    expect(f.journal.existsSync(), false);
    final snapshot = await f.controller.current();
    expect(snapshot.errors, contains('locale'));
    expect(snapshot.values, contains('timezone'));
  });

  test(
    'cancelled authorization leaves previous journal and target intact',
    () async {
      final f = Fixture();
      await f.controller.applyRegion(EnvironmentRegion.jp);
      final old = jsonDecode(f.journal.readAsStringSync());
      final before = Map.of(f.mac.values);
      f.mac.onWrite = (key, value) {
        if (key == 'locale') throw StateError('cancelled');
        return value;
      };
      await expectLater(
        f.controller.applyRegion(EnvironmentRegion.us),
        throwsA(predicate((e) => e.toString().contains('cancelled'))),
      );
      expect(f.mac.values, before);
      expect(jsonDecode(f.journal.readAsStringSync()), old);
    },
  );

  test(
    'verification failure rolls back in reverse; failed originals stay pending',
    () async {
      final f = Fixture();
      f.mac.onWrite = (key, value) {
        if (key == 'locale') return f.mac.values[key];
        if (key == 'timezone' && value == 'Europe/Paris') {
          throw StateError('cannot restore yet');
        }
        return value;
      };
      await expectLater(
        f.controller.applyRegion(EnvironmentRegion.de),
        throwsA(predicate((e) => e.toString().contains('Still to restore'))),
      );
      expect((await f.controller.current()).journal.original, {
        'timezone': 'Europe/Paris',
        'autoTimezone': true,
      });
      expect(f.mac.values['autoTimezone'], false);
      await expectLater(
        f.controller.restore(exactKey: 'autoTimezone'),
        messageError,
      );
      await expectLater(f.controller.restore(), messageError);
      f.mac.onWrite = null;
      await f.controller.restore();
      expect(f.mac.values['autoTimezone'], true);
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'restores all independent keys when read-back of one key fails',
    () async {
      final f = Fixture();
      await f.controller.applyRegion(EnvironmentRegion.hk);
      f.mac.onWrite = (key, value) =>
          key == 'locale' ? f.mac.values[key] : value;
      await expectLater(f.controller.restore(), messageError);
      expect((await f.controller.current()).journal.original, {
        'locale': 'fr_FR',
      });
      f.mac.onWrite = null;
      await f.controller.restore();
      expect(f.mac.values['locale'], 'fr_FR');
    },
  );

  test('refuses to overwrite a corrupted journal', () async {
    final f = Fixture();
    f.journal.writeAsStringSync('{');
    await expectLater(
      f.controller.setServiceDns('Wi-Fi', '1.1.1.1'),
      throwsFormatException,
    );
    expect(f.journal.readAsStringSync(), '{');
    expect(f.mac.writes, isEmpty);
  });
}
