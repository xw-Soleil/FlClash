import 'package:flutter/services.dart';

class GuardNotifications {
  const GuardNotifications();

  static const _channel = MethodChannel('com.follow.clash/guardAlerts');

  Future<bool> requestPermission() => _invoke('requestPermission');

  Future<bool> post(String title, String body) {
    if (title.trim().isEmpty || body.trim().isEmpty) return Future.value(false);
    return _invoke('post', {'title': title, 'body': body});
  }

  Future<bool> _invoke(String method, [Map<String, String>? values]) async {
    try {
      return await _channel.invokeMethod<Object>(method, values) == true;
    } on Exception {
      return false;
    }
  }
}
