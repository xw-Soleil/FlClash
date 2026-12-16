import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/constant.dart';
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
  void Function()? _cancel;

  int _generation = 0;
  void cancel() {
    _generation++;
    _cancel?.call();
  }

  static final _language = RegExp(r'^[a-zA-Z]{1,8}(?:-[a-zA-Z0-9]{1,8}){0,6}$');

  static Future<BrowserCheck?> _readResult(
    HttpRequest request,
    String header,
    bool chrome,
  ) async {
    if (request.headers.contentType?.mimeType != 'application/json' ||
        request.contentLength < 1 ||
        request.contentLength > 4096) {
      return null;
    }
    final data = jsonDecode(
      await utf8.decoder
          .bind(request)
          .join()
          .timeout(const Duration(seconds: 3)),
    );
    if (data is! Map) return null;
    final languages = data['languages'];
    final zone = data['zone'];
    if (zone is! String ||
        zone.length > 100 ||
        !validTimezone(zone) ||
        languages is! List ||
        languages.length > 32 ||
        languages.any((v) => v is! String || !_language.hasMatch(v))) {
      return null;
    }
    final primary = header.split(',').first.split(';').first.trim();
    return BrowserCheck(
      acceptLanguage: _language.hasMatch(primary) ? primary : '',
      languages: List.unmodifiable(languages.cast<String>()),
      timezone: zone,
      chrome: chrome,
    );
  }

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
    bool preferChrome = false,
    bool background = false,
    void Function(BrowserCheck?)? onResult,
  }) async {
    cancel();
    if (chromeProfile != null && !validChromeProfile(chromeProfile)) {
      throw MessageException(
        currentAppLocalizations.macEnvInvalid(chromeProfile),
      );
    }
    final generation = _generation;
    final path = '/${_token()}';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    if (generation != _generation) {
      await server.close(force: true);
      return;
    }
    final origin = 'http://127.0.0.1:${server.port}';
    final resultPath = '/${_token()}';
    var served = false;
    var finished = false;
    var receiving = false;
    var capturedHeader = '';
    var chrome = false;
    late final Timer timer;
    void finish({BrowserCheck? result, bool notify = false}) {
      if (finished) return;
      finished = true;
      _cancel = null;
      timer.cancel();
      unawaited(server.close(force: true));
      if (notify) onResult?.call(result);
    }

    _cancel = finish;
    timer = Timer(timeout, () => finish(notify: true));
    server.listen((request) async {
      final response = request.response..persistentConnection = false;
      final local =
          request.headers.host == server.address.address &&
          request.headers.port == server.port;
      final valid =
          local &&
          !served &&
          request.method == 'GET' &&
          request.uri.toString() == path;
      try {
        if (local &&
            served &&
            !receiving &&
            onResult != null &&
            request.method == 'POST' &&
            request.uri.toString() == resultPath &&
            request.headers.value('origin') == origin) {
          receiving = true;
          final result = await _readResult(request, capturedHeader, chrome);
          response.statusCode = result == null
              ? HttpStatus.badRequest
              : HttpStatus.noContent;
          await response.close();
          if (result != null) finish(result: result, notify: true);
          receiving = false;
          return;
        }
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
            "default-src 'none'; script-src 'nonce-$nonce'; connect-src 'self'; frame-ancestors 'none'",
          );
        final strings = currentAppLocalizations;
        final header = request.headers['accept-language']?.join(', ') ?? '';
        capturedHeader = header;
        final agent = request.headers['user-agent']?.join(' ') ?? '';
        chrome =
            agent.contains('Chrome/') &&
            !agent.contains('Edg/') &&
            !agent.contains('OPR/');
        final escape = const HtmlEscape().convert;
        final country = profile == null
            ? region?.label(strings) ?? strings.none
            : profile.city == null
            ? profile.countryCode
            : '${profile.countryCode} (${profile.city})';
        String js(String? value) =>
            jsonEncode(value).replaceAll('<', r'\u003c');
        response.write(
          '''<!doctype html><meta charset="utf-8"><title>$appDisplayName · ${escape(strings.macEnvVerify)}</title>
<h1>$appDisplayName · ${escape(strings.macEnvVerify)}</h1>
<p>${escape(strings.macEnvLocalBrowserHint)}</p>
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
${onResult == null ? '' : '''
fetch(${js(resultPath)}, {
  method: 'POST', headers: {'Content-Type':'application/json'},
  credentials: 'omit', body: JSON.stringify({zone, languages: navigator.languages.slice(0, 32)})
})${background ? '.then(response => { if (response.ok) window.close(); })' : ''}.catch(() => {});
'''}
</script>''',
        );
        await response.close();
      } on Object {
        receiving = false;
        if (valid) finish(notify: true);
        try {
          response.statusCode = HttpStatus.badRequest;
          await response.close();
        } catch (_) {}
      } finally {
        if (valid && onResult == null) finish();
      }
    }, onError: (Object _) => finish(notify: true));
    final url = Uri(
      scheme: 'http',
      host: server.address.address,
      port: server.port,
      path: path,
    );
    try {
      if (chromeProfile == null && !preferChrome && !background) {
        await openBrowser(url);
      } else {
        final result = await runner('/usr/bin/open', [
          if (background) '-g',
          if (chromeProfile == null && preferChrome) ...[
            '-b',
            'com.google.Chrome',
          ] else if (chromeProfile != null) ...[
            '-na',
            'Google Chrome',
            '--args',
            '--profile-directory=$chromeProfile',
          ],
          url.toString(),
        ]);
        if (result.exitCode != 0) {
          throw MessageException(
            currentAppLocalizations.macEnvInvalid(
              chromeProfile ?? 'Google Chrome',
            ),
          );
        }
      }
    } catch (_) {
      finish();
      rethrow;
    }
  }
}
