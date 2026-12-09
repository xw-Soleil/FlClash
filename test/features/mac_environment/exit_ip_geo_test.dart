import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fl_clash/features/mac_environment/exit_ip_geo.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixture.dart';

void main() {
  const ip = '2001:db8::1';
  const zone = 'America/New_York';
  const location = {'country_code': 'US', 'timezone': zone, 'city': 'New York'};
  const hosts = ['api.ipquery.io', 'ipwho.is', 'api.ip.sb', 'ip-api.com'];

  for (final (index, body) in [
    (0, {'location': location}),
    (
      1,
      {
        ...location,
        'timezone': {'id': zone},
        'success': true,
      },
    ),
    (1, location),
    (2, location),
    (
      3,
      {
        'countryCode': 'US',
        'timezone': zone,
        'city': 'New York',
        'status': 'success',
      },
    ),
  ]) {
    test(
      'resolves ${hosts[index]} with ${body['timezone']} and reuses the cached zone offline',
      () async {
        final urls = <Uri>[];
        final ports = <int?>[];
        final resolver = ExitIpGeoResolver(
          request: (url, port, timeout) async {
            urls.add(url);
            ports.add(port);
            return (
              status: 200,
              body: jsonEncode(
                url.host == hosts[index]
                    ? body
                    : {
                        'location': {'timezone': '../bad'},
                        'timezone': '',
                      },
              ),
            );
          },
        );
        final profile = await resolver.resolve(
          ip: ip,
          fallbackCountryCode: 'CA',
          proxyRunning: true,
          mixedPort: 8080,
          source: 'Claude',
        );
        expect(urls.map((u) => u.host), hosts.take(index + 1));
        expect(urls.map((u) => u.pathSegments.last), everyElement(ip));
        expect(ports, everyElement(8080));
        expect(urls.first.queryParameters, {'format': 'json'});
        if (index == 3) {
          expect(urls.last.queryParameters, {
            'fields': 'status,countryCode,city,timezone',
          });
        }
        expect(
          profile,
          EnvironmentProfile.fromExitGeo(
            ip: ip,
            countryCode: 'US',
            timezone: zone,
            city: 'New York',
            source: 'Claude',
          ),
        );
        final cached = await resolver.resolve(
          ip: ip,
          proxyRunning: false,
          mixedPort: null,
          source: 'Outbound',
        );
        expect(cached?.timezone, zone);
        expect(cached?.source, 'Outbound');
        expect(urls, hasLength(index + 1));
      },
    );
  }

  test(
    'failed sources use the supplied country and remain retryable',
    () async {
      var calls = 0;
      final resolver = ExitIpGeoResolver(
        request: (url, _, _) async {
          calls++;
          return switch (url.host) {
            'api.ipquery.io' => throw const SocketException('offline'),
            'ipwho.is' => (
              status: 200,
              body: jsonEncode({...location, 'success': false}),
            ),
            'api.ip.sb' => (status: 503, body: jsonEncode(location)),
            _ => (
              status: 200,
              body: jsonEncode({...location, 'status': 'fail'}),
            ),
          };
        },
      );
      final fallback = await resolver.resolve(
        ip: ip,
        proxyRunning: true,
        mixedPort: 1,
        fallbackCountryCode: ' uk ',
      );
      expect(
        (
          fallback?.countryCode,
          fallback?.regionCode,
          fallback?.language,
          fallback?.timezone,
        ),
        ('GB', 'UK', 'en-GB', 'Europe/London'),
      );
      expect(
        await resolver.resolve(ip: ip, proxyRunning: true, mixedPort: 1),
        isNull,
      );
      expect(calls, 8);
      for (final (running, port) in [
        (false, 8080),
        (true, -1),
        (true, 0),
        (true, null),
        (true, 65536),
      ]) {
        expect(
          (await resolver.resolve(
            ip: ip,
            proxyRunning: running,
            mixedPort: port,
            fallbackCountryCode: 'KR',
          ))?.language,
          'ko-KR',
        );
      }
      expect(
        await resolver.resolve(
          ip: 'example.test',
          proxyRunning: true,
          mixedPort: 1,
          fallbackCountryCode: 'US',
        ),
        isNull,
      );
      expect(calls, 8);
    },
  );

  test(
    'limits cached addresses to 64 and bounds each request timeout',
    () async {
      var calls = 0;
      final resolver = ExitIpGeoResolver(
        timeout: const Duration(milliseconds: 10),
        request: (url, _, _) {
          calls++;
          if (url.host == hosts.first) {
            return Completer<({int status, String body})>().future;
          }
          return Future.value((status: 200, body: jsonEncode(location)));
        },
      );
      for (var i = 1; i <= 65; i++) {
        await resolver.resolve(
          ip: '192.0.2.$i',
          proxyRunning: true,
          mixedPort: 1,
        );
      }
      expect(
        await resolver.resolve(
          ip: '192.0.2.1',
          proxyRunning: false,
          mixedPort: null,
        ),
        isNull,
      );
      expect(
        (await resolver.resolve(
          ip: '192.0.2.2',
          proxyRunning: false,
          mixedPort: null,
        ))?.timezone,
        zone,
      );
      expect(calls, 130);
    },
  );

  test(
    'HTTP transport uses the loopback proxy and rejects oversized bodies and redirects',
    () async {
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      final urls = <Uri>[];
      var status = 200;
      var body = jsonEncode({
        'status': 'success',
        'countryCode': 'NL',
        'timezone': 'Europe/Amsterdam',
      });
      proxy.listen((request) async {
        final response = request.response;
        if (request.method == 'CONNECT') {
          response.statusCode = 403;
        } else {
          urls.add(request.uri);
          response.statusCode = status;
          if (status == 302) {
            response.headers.set('Location', 'http://example.test/redirected');
          }
          response.write(body);
        }
        await response.close();
      });
      Future<EnvironmentProfile?> resolve() =>
          HttpOverrides.runWithHttpOverrides(
            () => ExitIpGeoResolver().resolve(
              ip: ip,
              proxyRunning: true,
              mixedPort: proxy.port,
            ),
            LoopbackTransport(),
          );
      expect((await resolve())?.language, 'nl-NL');
      body += ' ' * (32 * 1024);
      expect(await resolve(), isNull);
      status = 302;
      expect(await resolve(), isNull);
      expect(urls, hasLength(3));
      expect(urls.map((u) => u.host), everyElement('ip-api.com'));
    },
  );

  test('country defaults, overrides, validation and value equality', () {
    for (final (country, timezone, language) in [
      ('US', 'America/Los_Angeles', 'en-US'),
      ('KR', 'Asia/Seoul', 'ko-KR'),
      ('CA', 'America/Toronto', 'en-CA'),
      ('CH', 'Europe/Zurich', 'de-CH'),
      ('NZ', 'Pacific/Auckland', 'en-NZ'),
      ('CN', 'Asia/Shanghai', 'zh-CN'),
      ('XX', 'Etc/UTC', 'en-US'),
    ]) {
      final profile = EnvironmentProfile.fromExitGeo(
        ip: ip,
        countryCode: country,
        timezone: '../invalid',
      );
      expect(profile.timezone, timezone);
      expect(profile.language, language);
      expect(
        EnvironmentProfile.defaultTimezoneForCountry(country.toLowerCase()),
        timezone,
      );
      expect(profile.regionCode, country == 'US' ? 'US' : isNull);
      expect(profile.locale, language.replaceAll('-', '_'));
      final copy = EnvironmentProfile.fromExitGeo(ip: ip, countryCode: country);
      expect({profile, copy}, hasLength(1));
    }
    expect(
      EnvironmentProfile.fromExitGeo(
        ip: ip,
        countryCode: 'XX',
        timezone: 'Etc/GMT+3',
      ).timezone,
      'Etc/GMT+3',
    );
    const geo = ExitIpGeo(
      ip: ip,
      timezone: zone,
      city: 'New York',
      countryCode: 'US',
    );
    expect({
      geo,
      ExitIpGeo(
        ip: geo.ip,
        timezone: geo.timezone,
        city: geo.city,
        countryCode: geo.countryCode?.toUpperCase(),
      ),
    }, hasLength(1));
    expect(geo, isNot(const ExitIpGeo(ip: ip)));
  });
}
