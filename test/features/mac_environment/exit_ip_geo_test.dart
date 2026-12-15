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
  const hosts = ['ipwho.is', 'api.ip.sb', 'ip-api.com', 'api.ipquery.io'];
  const ipApi = {
    'countryCode': 'US',
    'timezone': zone,
    'city': 'New York',
    'status': 'success',
  };

  for (final (host, body) in [
    ('api.ipquery.io', {'location': location}),
    (
      'ipwho.is',
      {
        ...location,
        'timezone': {'id': zone},
        'success': true,
      },
    ),
    ('ipwho.is', location),
    ('api.ip.sb', location),
    ('ip-api.com', ipApi),
  ]) {
    test('reads $host with ${body['timezone']}; a lone answer is used but '
        'asked again', () async {
      final urls = <Uri>[];
      final ports = <int?>[];
      final resolver = ExitIpGeoResolver(
        request: (url, port, timeout) async {
          urls.add(url);
          ports.add(port);
          return (
            status: 200,
            body: jsonEncode(
              url.host == host
                  ? body
                  : {
                      'location': {'timezone': '../bad'},
                      'timezone': '',
                    },
            ),
          );
        },
      );
      Future<EnvironmentProfile?> online() => resolver.resolve(
        ip: ip,
        fallbackCountryCode: 'CA',
        proxyRunning: true,
        mixedPort: 8080,
        source: 'Claude',
      );
      final profile = await online();
      expect(urls.map((u) => u.host), hosts);
      expect(urls.map((u) => u.pathSegments.last), everyElement(ip));
      expect(ports, everyElement(8080));
      expect(urls.last.queryParameters, {'format': 'json'});
      expect(urls[2].queryParameters, {
        'fields': 'status,countryCode,city,timezone',
      });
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
      expect(
        await resolver.resolve(ip: ip, proxyRunning: false, mixedPort: null),
        isNull,
      );
      expect(await online(), profile);
      expect(urls, hasLength(8));
    });
  }

  test('the zone most sources name wins over the first answer and is '
      'kept', () async {
    Map<String, Object> at(String city, String timezone) => {
      'country_code': 'US',
      'timezone': timezone,
      'city': city,
    };
    var calls = 0;
    final resolver = ExitIpGeoResolver(
      request: (url, _, _) async {
        calls++;
        return (
          status: 200,
          body: jsonEncode(switch (url.host) {
            'api.ipquery.io' => {
              'location': at('Richardson', 'America/Chicago'),
            },
            'ipwho.is' => {
              ...at('Los Angeles', 'America/Los_Angeles'),
              'success': true,
            },
            'api.ip.sb' => at('Irvine', 'America/Los_Angeles'),
            _ => {
              ...ipApi,
              'city': 'Irvine',
              'timezone': 'America/Los_Angeles',
            },
          }),
        );
      },
    );
    final profile = await resolver.resolve(
      ip: ip,
      proxyRunning: true,
      mixedPort: 1,
    );
    expect(profile?.timezone, 'America/Los_Angeles');
    expect(profile?.city, 'Los Angeles');
    final kept = await resolver.resolve(
      ip: ip,
      proxyRunning: false,
      mixedPort: null,
    );
    expect(kept?.timezone, 'America/Los_Angeles');
    await resolver.resolve(ip: ip, proxyRunning: true, mixedPort: 1);
    expect(calls, 4);
  });

  test('sources that split evenly go to the earlier one and are asked '
      'again', () async {
    var calls = 0;
    final resolver = ExitIpGeoResolver(
      request: (url, _, _) async {
        calls++;
        return switch (url.host) {
          'api.ip.sb' => (status: 200, body: jsonEncode(location)),
          'api.ipquery.io' => (
            status: 200,
            body: jsonEncode({
              'location': {...location, 'timezone': 'America/Chicago'},
            }),
          ),
          _ => (status: 503, body: ''),
        };
      },
    );
    Future<EnvironmentProfile?> online() =>
        resolver.resolve(ip: ip, proxyRunning: true, mixedPort: 1);
    expect((await online())?.timezone, zone);
    expect((await online())?.timezone, zone);
    expect(calls, 8);
  });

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
        ('GB', 'UK', 'en-US', 'Europe/London'),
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
          'en-US',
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
          return Future.value((
            status: 200,
            body: jsonEncode(
              url.host == 'api.ipquery.io' ? {'location': location} : location,
            ),
          ));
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
      expect(calls, 260);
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
      expect((await resolve())?.language, 'en-US');
      body += ' ' * (32 * 1024);
      expect(await resolve(), isNull);
      status = 302;
      expect(await resolve(), isNull);
      expect(urls, hasLength(3));
      expect(urls.map((u) => u.host), everyElement('ip-api.com'));
    },
  );

  test('country defaults, overrides, validation and value equality', () {
    expect(
      EnvironmentProfile.fromExitGeo(
        ip: ip,
        countryCode: ' ae ',
        timezone: 'Etc/UTC',
      ).timezone,
      'Asia/Dubai',
    );
    for (final (country, timezone, locale) in [
      ('US', 'America/Los_Angeles', 'en_US'),
      ('AE', 'Asia/Dubai', 'en_AE'),
      ('KR', 'Asia/Seoul', 'en_KR'),
      ('CA', 'America/Toronto', 'en_CA'),
      ('CH', 'Europe/Zurich', 'en_CH'),
      ('NZ', 'Pacific/Auckland', 'en_NZ'),
      ('CN', 'Asia/Shanghai', 'en_CN'),
      ('XX', 'Etc/UTC', 'en_US'),
    ]) {
      final profile = EnvironmentProfile.fromExitGeo(
        ip: ip,
        countryCode: country,
        timezone: '../invalid',
      );
      expect(profile.timezone, timezone);
      expect(profile.language, 'en-US');
      expect(profile.chromeLanguages, ['en-US', 'en']);
      expect(
        EnvironmentProfile.defaultTimezoneForCountry(country.toLowerCase()),
        timezone,
      );
      expect(
        profile.regionCode,
        {'US', 'AE'}.contains(country) ? country : isNull,
      );
      expect(profile.locale, locale);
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
