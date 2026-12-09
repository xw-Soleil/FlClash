import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:url_launcher/url_launcher.dart';

import 'mac_environment_models.dart';
import 'mac_settings_adapter.dart';

class BrowserLanguageVerifier {
  BrowserLanguageVerifier({
    this.openBrowser = _openDefault,
    this.runner = runMacCommand,
    this.timeout = const Duration(seconds: 90),
  });

  final Future<void> Function(Uri) openBrowser;
  final ProcessRunner runner;
  final Duration timeout;

  static Future<void> _openDefault(Uri url) async {
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      throw MessageException(currentAppLocalizations.macEnvInvalid(url.host));
    }
  }

  static String _token() {
    final random = Random.secure();
    return base64Url
        .encode(List.generate(16, (_) => random.nextInt(256)))
        .replaceAll('=', '');
  }

  Future<void> open(
    EnvironmentRegion? region, {
    EnvironmentProfile? profile,
    String? chromeProfile,
  }) async {
    if (chromeProfile != null && !validChromeProfile(chromeProfile)) {
      throw MessageException(
        currentAppLocalizations.macEnvInvalid(chromeProfile),
      );
    }
    final path = '/${_token()}';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final timer = Timer(timeout, () => server.close(force: true));
    var served = false;
    server.listen((request) async {
      final response = request.response..persistentConnection = false;
      final valid =
          !served && request.method == 'GET' && request.uri.toString() == path;
      try {
        if (!valid) {
          response.statusCode = HttpStatus.notFound;
          await response.close();
          return;
        }
        served = true;
        final nonce = _token();
        response.headers
          ..contentType = ContentType.html
          ..set('Cache-Control', 'no-store')
          ..set('Referrer-Policy', 'no-referrer')
          ..set(
            'Content-Security-Policy',
            "default-src 'none'; script-src 'nonce-$nonce'; frame-ancestors 'none'",
          );
        final strings = currentAppLocalizations;
        final header = request.headers['accept-language']?.join(', ') ?? '';
        final escape = const HtmlEscape().convert;
        final country = profile == null
            ? region?.label(strings) ?? strings.none
            : profile.city == null
            ? profile.countryCode
            : '${profile.countryCode} (${profile.city})';
        String js(String? value) =>
            jsonEncode(value).replaceAll('<', r'\u003c');
        response.write(
          '''<!doctype html><meta charset="utf-8"><title>${escape(strings.macEnvBrowser)}</title>
<h1>${escape(strings.macEnvVerify)}</h1>
<p>${escape(strings.country)}: ${escape(country)}</p>
<dl><dt>Accept-Language</dt><dd id="header">${escape(header)}</dd>
<dt>navigator.languages</dt><dd id="languages"></dd>
<dt>Intl.DateTimeFormat().resolvedOptions().timeZone</dt><dd id="zone"></dd></dl><p id="match"></p>
<script nonce="$nonce">
const byId = id => document.getElementById(id);
const zone = Intl.DateTimeFormat().resolvedOptions().timeZone;
byId('languages').textContent = navigator.languages.join(', ');
byId('zone').textContent = zone;
const language = ${js(profile?.language ?? region?.language)};
if (language) {
  const primary = byId('header').textContent.split(',')[0].split(';')[0].trim();
  const match = primary.toLowerCase() === language.toLowerCase() &&
    navigator.languages[0]?.toLowerCase() === language.toLowerCase() && zone === ${js(profile?.timezone ?? region?.timezone)};
  byId('match').textContent = match ? ${js(strings.macEnvMatch)} : ${js(strings.macEnvMismatch)};
}
</script>''',
        );
        await response.close();
      } on IOException {
        return;
      } finally {
        if (valid) {
          timer.cancel();
          await server.close(force: true);
        }
      }
    }, onDone: timer.cancel);
    final url = Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: path,
    );
    try {
      if (chromeProfile == null) {
        await openBrowser(url);
      } else {
        final result = await runner('/usr/bin/open', [
          '-na',
          'Google Chrome',
          '--args',
          '--profile-directory=$chromeProfile',
          url.toString(),
        ]);
        if (result.exitCode != 0) {
          throw MessageException(
            currentAppLocalizations.macEnvInvalid(chromeProfile),
          );
        }
      }
    } catch (_) {
      timer.cancel();
      await server.close(force: true);
      rethrow;
    }
  }
}
