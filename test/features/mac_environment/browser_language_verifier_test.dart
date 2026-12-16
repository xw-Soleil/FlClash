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
    'background checks request a non-activating local tab and can be cancelled',
    () async {
      final calls = <List<String>>[];
      final verifier = BrowserLanguageVerifier(
        runner: (cmd, args, {input}) async {
          calls.add([cmd, ...args]);
          return ProcessResult(1, 0, '', '');
        },
      );
      addTearDown(verifier.cancel);
      final cancelled = verifier.open(null, background: true);
      verifier.cancel();
      await cancelled;
      expect(calls, isEmpty);
      await verifier.open(
        null,
        background: true,
        preferChrome: true,
        onResult: (_) {},
      );
      expect(calls.single.take(4), [
        '/usr/bin/open',
        '-g',
        '-b',
        'com.google.Chrome',
      ]);
      final url = Uri.parse(calls.single.last);
      expect(url.host, '127.0.0.1');
      final html = await utf8.decoder.bind(await request(url)).join();
      expect(html, contains('if (response.ok) window.close()'));
    },
  );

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
      expect(page, contains('<h1>FlClash Guard · '));
      expect(page, contains('one-time page'));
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

  test(
    'reports the GET header and local script values once, only to the initiating app',
    () async {
      late Uri url;
      final results = <BrowserCheck?>[];
      final verifier = BrowserLanguageVerifier(
        openBrowser: (value) async => url = value,
      );
      addTearDown(verifier.cancel);
      await verifier.open(EnvironmentRegion.uk, onResult: results.add);
      final get = await client.getUrl(url);
      get.headers.set('Accept-Language', 'en-GB,en;q=0.9');
      get.headers.set('User-Agent', 'Chrome/140');
      final page = await utf8.decoder.bind(await get.close()).join();
      final postUrl = url.resolve(
        RegExp(r'fetch\("(/[a-zA-Z0-9_-]+)"').firstMatch(page)![1]!,
      );
      expect(postUrl.path, isNot(url.path));
      Future<int> post(String origin, String data) async {
        final req = await client.postUrl(postUrl);
        req.headers.contentType = ContentType.json;
        req.headers.set('origin', origin);
        req.headers.set('Accept-Language', 'fr');
        req.contentLength = utf8.encode(data).length;
        req.write(data);
        final response = await req.close();
        await response.drain<void>();
        return response.statusCode;
      }

      const data = '{"languages":["en-GB","en"],"zone":"Europe/London"}';
      expect(await post('http://other.test', data), 404);
      expect(await post(url.origin, '{"languages":[1],"zone":"UTC"}'), 400);
      expect(await post(url.origin, 'not json'), 400);
      expect(await post(url.origin, 'a' * 4097), 400);
      expect(results, isEmpty);
      expect(await post(url.origin, data), 204);
      await Future<void>.delayed(Duration.zero);
      final check = results.single!;
      expect(check.acceptLanguage, 'en-GB');
      expect(check.languages, ['en-GB', 'en']);
      expect(check.chrome, true);
      expect(check.matches('en-GB', 'Europe/London'), true);
      expect(check.matches('en-GB', 'Europe/Paris'), false);
      await expectLater(request(postUrl), throwsA(isA<IOException>()));
    },
  );

  test(
    'an unanswered check expires and a cancelled check stays silent',
    () async {
      final results = <BrowserCheck?>[];
      final verifier = BrowserLanguageVerifier(
        openBrowser: (_) async {},
        timeout: const Duration(milliseconds: 50),
      );
      await verifier.open(null, onResult: results.add);
      verifier.cancel();
      await verifier.open(null, onResult: results.add);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(results, [null]);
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
