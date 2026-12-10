import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'mac_environment_models.dart';

class ExitIpGeo {
  const ExitIpGeo({
    required this.ip,
    this.countryCode,
    this.timezone,
    this.city,
  });
  final String ip;
  final String? countryCode;
  final String? timezone;
  final String? city;

  @override
  bool operator ==(Object other) =>
      other is ExitIpGeo &&
      other.ip == ip &&
      other.countryCode == countryCode &&
      other.timezone == timezone &&
      other.city == city;

  @override
  int get hashCode => Object.hash(ip, countryCode, timezone, city);
}

typedef GeoRequest =
    Future<({int status, String body})> Function(
      Uri url,
      int? proxyPort,
      Duration timeout,
    );

Future<({int status, String body})> _requestGeo(
  Uri url,
  int? proxyPort,
  Duration timeout,
) async {
  final client = HttpClient()..connectionTimeout = timeout;
  if (proxyPort != null && proxyPort >= 1 && proxyPort <= 65535) {
    client.findProxy = (_) => 'PROXY 127.0.0.1:$proxyPort';
  }
  Future<({int status, String body})> fetch() async {
    final request = await client.getUrl(url);
    request
      ..followRedirects = false
      ..persistentConnection = false;
    final response = await request.close();
    final bytes = <int>[];
    if (response.statusCode == HttpStatus.ok) {
      await for (final chunk in response) {
        if (bytes.length + chunk.length > 32 * 1024) {
          throw const FormatException('Geolocation response exceeds 32 KiB');
        }
        bytes.addAll(chunk);
      }
    }
    return (status: response.statusCode, body: utf8.decode(bytes));
  }

  try {
    return await fetch().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

class ExitIpGeoResolver {
  ExitIpGeoResolver({
    this.timeout = const Duration(seconds: 5),
    GeoRequest request = _requestGeo,
  }) : _request = request;

  final Duration timeout;
  final GeoRequest _request;
  final _cache = <String, ExitIpGeo>{};

  static ExitIpGeo? _parse(
    String ip,
    String host,
    String body,
    String? fallbackCountry,
  ) {
    final json = jsonDecode(body);
    if (json is! Map) return null;
    final location = host == 'api.ipquery.io' ? json['location'] : json;
    if (location is! Map ||
        (host == 'ipwho.is' && location['success'] == false) ||
        (host == 'ip-api.com' && location['status'] != 'success')) {
      return null;
    }
    final zone = location['timezone'];
    final timezone = zone is Map ? zone['id'] : zone;
    if (timezone is! String || !validTimezone(timezone)) return null;
    final country =
        location[host == 'ip-api.com' ? 'countryCode' : 'country_code'];
    final countryCode = country is String && country.trim().isNotEmpty
        ? country
        : fallbackCountry;
    if (countryCode == null || countryCode.isEmpty) return null;
    return ExitIpGeo(
      ip: ip,
      countryCode: countryCode,
      timezone: timezone,
      city: location['city'] as String?,
    );
  }

  Future<ExitIpGeo?> _ask(
    Uri url,
    String ip,
    int port,
    String? fallback,
  ) async {
    try {
      final response = await _request(url, port, timeout).timeout(timeout);
      if (response.status != HttpStatus.ok) return null;
      return _parse(ip, url.host, response.body, fallback);
    } catch (_) {
      return null;
    }
  }

  /// One database can place a carrier's address at its head office, a time
  /// zone away, so every source is asked and the zone most of them name wins;
  /// the earlier source wins a tie. Only a zone two sources agree on is kept,
  /// so a lone answer is asked again.
  Future<EnvironmentProfile?> resolve({
    required String ip,
    String? fallbackCountryCode,
    required bool proxyRunning,
    required int? mixedPort,
    String? source,
  }) async {
    if (InternetAddress.tryParse(ip) == null) return null;
    var geo = _cache[ip];
    final fallback = fallbackCountryCode?.trim();
    if (geo == null &&
        proxyRunning &&
        mixedPort != null &&
        mixedPort >= 1 &&
        mixedPort <= 65535) {
      final answers = (await [
        for (final url in [
          Uri.https('ipwho.is', '/$ip'),
          Uri.https('api.ip.sb', '/geoip/$ip'),
          Uri.http('ip-api.com', '/json/$ip', {
            'fields': 'status,countryCode,city,timezone',
          }),
          Uri.https('api.ipquery.io', '/$ip', {'format': 'json'}),
        ])
          _ask(url, ip, mixedPort, fallback),
      ].wait).nonNulls.toList();
      final votes = <String?, int>{};
      for (final answer in answers) {
        votes.update(answer.timezone, (count) => count + 1, ifAbsent: () => 1);
      }
      final most = votes.values.fold(0, math.max);
      geo = answers.where((a) => votes[a.timezone] == most).firstOrNull;
      if (geo != null && most > 1) {
        if (_cache.length >= 64) _cache.remove(_cache.keys.first);
        _cache[ip] = geo;
      }
    }
    final country = geo?.countryCode ?? fallback;
    if (country == null || country.isEmpty) return null;
    return EnvironmentProfile.fromExitGeo(
      ip: ip,
      countryCode: country,
      timezone: geo?.timezone,
      city: geo?.city,
      source: source,
    );
  }
}
