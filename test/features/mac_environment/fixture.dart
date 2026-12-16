import 'dart:io';

import 'package:fl_clash/features/mac_environment/mac_environment_controller.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:fl_clash/features/mac_environment/mac_process.dart';
import 'package:fl_clash/features/mac_environment/mac_proxy_observation.dart';
import 'package:fl_clash/features/mac_environment/mac_settings_adapter.dart';
import 'package:flutter_test/flutter_test.dart';

class LoopbackTransport extends HttpOverrides {}

class MemoryMac extends MacSettingsAdapter {
  final values = <String, Object?>{
    'timezone': 'Europe/Paris',
    'autoTimezone': true,
    'languages': ['fr', 'en'],
    'locale': 'fr_FR',
    'dns:Wi-Fi': <String>[],
    'dns:USB': ['10.0.0.2'],
    'chrome:Default': null,
    'chromePolicy': null,
  };
  List<String>? managed;
  @override
  Future<List<String>?> managedChromeLanguages() async => managed;

  final writes = <String>[];
  final batches = <List<String>>[];
  final missingZones = <String>{};
  @override
  Future<bool> hasTimezone(String timezone) async =>
      !missingZones.contains(timezone);
  @override
  Future<void> writeMany(Map<String, Object?> values) {
    batches.add(values.keys.toList());
    return super.writeMany(values);
  }

  final detached = <Map<String, Object?>>[];
  @override
  Future<void> writeManyDetached(Map<String, Object?> values) async =>
      detached.add(Map.of(values));

  Object? Function(String, Object?)? onWrite;
  String? unreadable;
  bool servicesFail = false;
  bool profilesFail = false;
  bool advisoryFails = false;
  final terminated = <String>[];
  final cleared = <String>[];
  List<String> conflicts = [];
  MacProxyObservation? proxies;
  bool denyRecovery = false;
  @override
  Future<MacProxyObservation> observeProxies() async =>
      proxies ?? MacProxyObservation(possible: conflicts);
  List<String> claudeRunning = const [];
  var claudeKills = 0;
  @override
  Future<List<String>> killClaudeApps() async {
    claudeKills++;
    return claudeRunning;
  }

  @override
  Future<List<String>> terminateAiDesktopApps(List<String> apps) async {
    if (denyRecovery) throw StateError('quit denied');
    return terminated..addAll(apps);
  }

  @override
  Future<void> clearSystemProxies(List<String> services) async {
    if (denyRecovery) throw StateError('proxy cleanup denied');
    cleared.addAll(services);
  }

  @override
  Future<Object?> read(String key) async {
    if (key == unreadable) throw StateError('read $key');
    return values[key];
  }

  @override
  Future<void> write(String key, Object? value) async {
    writes.add(key);
    values[key] = onWrite == null ? value : onWrite!(key, value);
  }

  @override
  Future<void> preflight(List<String> keys) async {}
  @override
  Future<List<String>> listNetworkServices() async {
    if (servicesFail) throw StateError('network services');
    return ['Wi-Fi', 'USB'];
  }

  @override
  List<String> listChromeProfiles() {
    if (profilesFail) throw StateError('profiles');
    return ['Default'];
  }

  @override
  Future<List<MacProcess>> detectAiProcesses() async {
    if (advisoryFails) throw StateError('ps');
    return parseMacProcesses(
      '32 /Applications/Claude.app/Contents/MacOS/Claude',
      aiAppLabels,
    );
  }

  @override
  Future<void> revealProcess(MacProcess process) async {}

  @override
  Future<void> forceQuitProcess(MacProcess process) async {}

  @override
  Future<List<DnsProbeResult>> testDnsResolution(
    List<String> servers, {
    String host = 'example.com',
  }) async => [
    DnsProbeResult(servers.firstOrNull ?? '', ['192.0.2.10']),
  ];
}

class Fixture {
  Fixture() {
    addTearDown(() => dir.deleteSync(recursive: true));
  }
  final dir = Directory.systemTemp.createTempSync('mac-environment-');
  final mac = MemoryMac();
  late final controller = MacEnvironmentController(dir.path, mac);
  File get journal => File('${dir.path}/environment-v2.json');
  File get guardMarker => File('${dir.path}/environment-guard.active');
}
