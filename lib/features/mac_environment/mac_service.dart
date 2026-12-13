import 'dart:async';

import 'package:fl_clash/common/app_localizations.dart';
import 'package:fl_clash/common/exception.dart';
import 'package:fl_clash/features/mac_environment/mac_environment_models.dart';
import 'package:flutter/services.dart';

enum EnvironmentServiceStatus {
  unsupported,
  unsigned,
  disabled,
  pending,
  enabled,
  disconnected,
  unavailable,
}

abstract final class MacEnvironmentService {
  static const _channel = MethodChannel('com.follow.clash.environment');

  static Future<EnvironmentServiceStatus> status() async {
    try {
      final name = await _channel
          .invokeMethod<String>('status')
          .timeout(const Duration(seconds: 6));
      return EnvironmentServiceStatus.values.firstWhere(
        (item) => item.name == name,
        orElse: () => EnvironmentServiceStatus.unavailable,
      );
    } on Exception {
      return EnvironmentServiceStatus.unavailable;
    }
  }

  static Future<void> setRegistered(bool enabled) async {
    final result = await _channel
        .invokeMethod<Object>(enabled ? 'register' : 'unregister')
        .timeout(const Duration(seconds: 15));
    if (result != null) throw _failure();
  }

  static Future<void> openSettings() => _channel.invokeMethod<void>('settings');

  static MessageException _failure() =>
      MessageException(currentAppLocalizations.macEnvDaemonFailed);

  static Future<bool> tryApply(Map<String, Object?> values) async {
    if (values.isEmpty ||
        values.keys.any((key) => key != 'timezone' && key != 'autoTimezone')) {
      return false;
    }
    final zone = values['timezone'];
    if (values.containsKey('timezone') &&
        (zone is! String || !validTimezone(zone))) {
      throw _failure();
    }
    final automatic = !values.containsKey('autoTimezone')
        ? 0
        : switch (values['autoTimezone']) {
            null => 1,
            false => 2,
            true => 3,
            _ => throw _failure(),
          };
    try {
      final result = await _channel
          .invokeMethod<String>('apply', {
            'zone': zone,
            'automatic': automatic,
            'automaticFirst': values.keys.first == 'autoTimezone',
          })
          .timeout(const Duration(seconds: 15));
      // Replaying an ambiguous write through the password prompt could undo a later change.
      return switch (result) {
        'enabled' => true,
        'unsigned' ||
        'unsupported' ||
        'pending' ||
        'disabled' ||
        'unavailable' => false,
        _ => throw _failure(),
      };
    } on MissingPluginException {
      return false;
    } on PlatformException {
      throw _failure();
    } on TimeoutException {
      throw _failure();
    }
  }
}
