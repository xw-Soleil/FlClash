import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/browser_language_verifier.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  late HttpClient client;
  setUp(() {
    client = LoopbackTransport().createHttpClient(null)
      ..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
  });

  Future<HttpClientResponse> request(
    Uri uri, {
    String method = 'GET',
    String? language,
  }) async {
    final req = await client.openUrl(method, uri);
    if (language != null) req.headers.set('Accept-Language', language);
    return req.close();
  }

  test(
    'one-use loopback page escapes header and restricts script to its own nonce',
    () async {
      late Uri url;
      await BrowserLanguageVerifier(
        openBrowser: (u) async => url = u,
      ).open(EnvironmentRegion.uk);
      expect(url.host, '127.0.0.1');
      expect(
        base64Url.decode(base64Url.normalize(url.path.substring(1))),
        hasLength(16),
      );
      for (final response in [
        await request(url.replace(path: '/')),
        await request(url, method: 'POST'),
        await request(url.replace(query: 'bad')),
      ]) {
        expect(response.statusCode, 404);
        await response.drain<void>();
      }
      final response = await request(
        url,
        language: 'en-GB,<script>bad()</script>',
      );
      final page = await utf8.decoder.bind(response).join();
      expect(response.statusCode, 200);
      expect(response.headers.value('Cache-Control'), 'no-store');
      expect(response.headers.value('Referrer-Policy'), 'no-referrer');
      final policy = response.headers.value('Content-Security-Policy')!;
      final nonce = RegExp('nonce-([A-Za-z0-9_-]+)').firstMatch(policy)![1];
      expect(policy, contains("default-src 'none'"));
      expect(policy, contains("frame-ancestors 'none'"));
      expect(page, contains('nonce="$nonce"'));
      expect(page, contains('&lt;script&gt;'));
      expect(page, isNot(contains('<script>bad()')));
      for (final part in [
        'navigator.languages',
        'Intl.DateTimeFormat().resolvedOptions().timeZone',
        'en-GB',
        'Europe/London',
      ]) {
        expect(page, contains(part));
      }
      await expectLater(request(url), throwsA(isA<IOException>()));
    },
  );

  test(
    'city profile overrides the preset and escapes the geolocation label',
    () async {
      late Uri url;
      final profile = EnvironmentProfile.fromExitGeo(
        ip: '192.0.2.1',
        countryCode: 'US',
        timezone: 'America/New_York',
        city: '<New York>',
      );
      await BrowserLanguageVerifier(
        openBrowser: (u) async => url = u,
      ).open(EnvironmentRegion.jp, profile: profile);
      final page = await utf8.decoder.bind(await request(url)).join();
      expect(page, contains('US (&lt;New York&gt;)'));
      expect(page, contains('America/New_York'));
      expect(page, contains('en-US'));
      expect(page, isNot(contains('Asia/Tokyo')));
    },
  );

  test(
    'launches only a validated Chrome profile using separate arguments',
    () async {
      late List<String> command;
      final verifier = BrowserLanguageVerifier(
        runner: (exe, args, {input}) async {
          command = [exe, ...args];
          return ProcessResult(1, 0, '', '');
        },
      );
      await expectLater(
        verifier.open(null, chromeProfile: '../Preferences'),
        throwsA(isA<MessageException>()),
      );
      await verifier.open(null, chromeProfile: 'Profile 2');
      expect(command.sublist(0, 5), [
        '/usr/bin/open',
        '-na',
        'Google Chrome',
        '--args',
        '--profile-directory=Profile 2',
      ]);
      final response = await request(Uri.parse(command.last));
      expect(response.statusCode, 200);
      await response.drain<void>();
    },
  );

  test('closes the listener on launch failure and on timeout', () async {
    late Uri failed;
    final verifier = BrowserLanguageVerifier(
      runner: (exe, args, {input}) async {
        failed = Uri.parse(args.last);
        return ProcessResult(1, 1, '', 'failed');
      },
    );
    await expectLater(
      verifier.open(null, chromeProfile: 'Default'),
      throwsA(isA<MessageException>()),
    );
    await expectLater(request(failed), throwsA(isA<IOException>()));
    late Uri expired;
    await BrowserLanguageVerifier(
      timeout: Duration.zero,
      openBrowser: (uri) async {
        expired = uri;
        await Future<void>.delayed(Duration.zero);
      },
    ).open(null);
    await expectLater(request(expired), throwsA(isA<IOException>()));
  });
}
