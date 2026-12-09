import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  final messageError = throwsA(isA<MessageException>());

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
        '{"chromeLanguageMode":"next","stopGuardEnabled":"broken"}',
      ]) {
        file.writeAsStringSync(raw);
        expect((await fixture.controller.readPrefs()).toJson(), defaults);
        expect(file.readAsStringSync(), raw);
      }
      final prefs = const EnvironmentGuardPrefs().copyWith(
        autoMatchExitIp: true,
        autoRestoreOnStop: true,
        stopGuardEnabled: false,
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
      expect(snapshot.targetLanguage, 'en-GB');
      expect(snapshot.currentLanguage, isNull);
    },
  );

  test(
    'a user setting failure rolls back all changed admin settings in one batch',
    () async {
      final f = Fixture();
      f.mac.values['networkTime'] = true;
      final original = Map.of(f.mac.values);
      f.mac.onWrite = (key, value) {
        if (key == 'locale') throw StateError('failed locale');
        return value;
      };
      await expectLater(
        f.controller.applyRegion(EnvironmentRegion.jp),
        messageError,
      );
      expect(f.mac.batches.last, ['timezone', 'networkTime', 'autoTimezone']);
      expect(f.mac.batches, hasLength(3));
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
      expect(f.mac.batches.last, ['networkTime']);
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
      expect(
        remaining.keys,
        containsAll(['timezone', 'autoTimezone', 'networkTime']),
      );
    },
  );

  test(
    'after partial batch execution only provably restored keys leave the journal',
    () async {
      final f = Fixture();
      f.mac.values['networkTime'] = true;
      await f.controller.applyRegion(EnvironmentRegion.jp);
      await f.controller.setServiceDns('Wi-Fi', '1.1.1.1');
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
      expect(f.journal.existsSync(), false);
    },
  );

  test(
    'policy and network time restore exact first originals after a later apply or failure',
    () async {
      final fixture = Fixture();
      fixture.mac.values.addAll({
        'networkTime': true,
        'chromePolicy': ['fr', 'de'],
      });
      await fixture.controller.applyRegion(
        EnvironmentRegion.hk,
        chromeProfile: 'Default',
      );
      expect(fixture.mac.values['chromePolicy'], ['zh-HK', 'zh']);
      expect(fixture.mac.values['chrome:Default'], isNull);
      expect(fixture.mac.values['networkTime'], false);
      fixture.mac.onWrite = (key, value) {
        if (key == 'locale' && value == 'ja_JP') throw StateError('denied');
        return value;
      };
      await expectLater(
        fixture.controller.applyRegion(EnvironmentRegion.jp),
        messageError,
      );
      expect(fixture.mac.values['networkTime'], false);
      expect(
        (await fixture.controller.current()).journal.original['networkTime'],
        true,
      );
      await fixture.controller.restore();
      expect(fixture.mac.values['networkTime'], true);
      expect(fixture.mac.values['chromePolicy'], ['fr', 'de']);
    },
  );

  test('seven distinct presets, including the ISO country code for the UK', () {
    expect(EnvironmentRegion.values.map((r) => r.code), [
      'US',
      'JP',
      'HK',
      'TW',
      'SG',
      'UK',
      'DE',
    ]);
    expect(
      EnvironmentRegion.values
          .map((r) => r.label(currentAppLocalizations))
          .toSet(),
      hasLength(7),
    );
    expect(EnvironmentRegion.uk.countryCode, 'GB');
    expect(EnvironmentRegion.tw.locale, 'zh_TW');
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
        legacy: true,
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
      expect(f.mac.values['chrome:Default'], 'en-GB,en');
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

  test(
    'DNS and network time can be restored independently across services',
    () async {
      final f = Fixture();
      await expectLater(f.controller.setServiceDns('Bogus', ''), messageError);
      await expectLater(
        f.controller.setServiceDns('USB', 'host'),
        messageError,
      );
      expect(f.journal.existsSync(), false);
      await f.controller.setServiceDns('Wi-Fi', '::1,1.1.1.1');
      await f.controller.setServiceDns('USB', '');
      await f.controller.enableNetworkTime();
      expect(f.mac.values['timezone'], 'Europe/Paris');
      await f.controller.restore(exactKey: 'dns:Wi-Fi');
      expect(f.mac.values['dns:Wi-Fi'], isEmpty);
      final snapshot = await f.controller.current();
      expect(snapshot.journal.original, {
        'dns:USB': ['10.0.0.2'],
        'networkTime': false,
      });
      await f.controller.restore();
      expect(f.mac.values['networkTime'], false);
      expect(f.mac.values['dns:USB'], ['10.0.0.2']);
      await f.controller.restore();
    },
  );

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

  test(
    'restores legacy settings and refuses to overwrite corrupted JSON',
    () async {
      final f = Fixture();
      final legacy = File('${f.dir.path}/spoof-state.json')
        ..writeAsStringSync(
          jsonEncode({
            'timezone': 'Europe/Berlin',
            'languages': ['de'],
            'locale': 'de_DE',
            'autoTimezone': false,
          }),
        );
      final snapshot = await f.controller.current();
      expect(snapshot.journal.legacy, true);
      await f.controller.restore();
      expect(legacy.existsSync(), false);
      expect(f.mac.values['timezone'], 'Europe/Berlin');
      f.journal.writeAsStringSync('{');
      await expectLater(
        f.controller.enableNetworkTime(),
        throwsFormatException,
      );
      expect(f.journal.readAsStringSync(), '{');
    },
  );
}
