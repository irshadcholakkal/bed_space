import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'push_browser.dart' as browser;
import 'saas_service.dart';

/// Where push notifications stand on this device.
enum PushState {
  /// This device gets the daily summary.
  on,
  off,

  /// The owner blocked notifications for this site in the browser.
  denied,

  /// iPhone/iPad: works only after "Add to Home Screen".
  needsInstall,

  /// Not available here (old browser, development build, no server).
  unsupported,
}

/// Turns phone/computer notifications on and off through the
/// push-notifications Edge Function. Replaceable parts make it testable.
class PushService {
  PushService({
    Future<String> Function()? state,
    Future<String> Function(String key)? enable,
    Future<String> Function()? disable,
    Future<Map<String, dynamic>> Function(Map<String, dynamic> body)? call,
  })  : _available = state != null || SaasService.configured,
        _state = state ?? browser.pushState,
        _enable = enable ?? browser.enablePush,
        _disable = disable ?? browser.disablePush,
        _call = call ?? _invoke;

  /// Push needs the Supabase server (always true with a test [state]).
  final bool _available;
  final Future<String> Function() _state;
  final Future<String> Function(String key) _enable;
  final Future<String> Function() _disable;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> body) _call;

  static Future<Map<String, dynamic>> _invoke(Map<String, dynamic> body) async {
    final response = await SaasService.client.functions
        .invoke('push-notifications', body: body)
        .timeout(const Duration(seconds: 30));
    return Map<String, dynamic>.from(response.data as Map);
  }

  Future<PushState> state() async {
    if (!_available) return PushState.unsupported;
    return switch (await _state()) {
      'on' => PushState.on,
      'off' => PushState.off,
      'denied' => PushState.denied,
      'install' => PushState.needsInstall,
      _ => PushState.unsupported,
    };
  }

  /// Asks the browser for permission and registers this device. Returns the
  /// new state (off when the owner declined the browser prompt).
  Future<PushState> turnOn({required int daysBefore}) async {
    final config = await _call({'action': 'config'});
    final key = config['public_key'];
    if (key is! String || key.isEmpty) {
      throw StateError('Notifications are not set up on the server yet.');
    }
    final subscription = await _enable(key);
    if (subscription.isEmpty) {
      return await state() == PushState.denied
          ? PushState.denied
          : PushState.off;
    }
    await _call({
      'action': 'subscribe',
      'subscription': jsonDecode(subscription),
      'days_before': daysBefore,
      'time_zone': browser.browserTimeZone(),
    });
    return PushState.on;
  }

  Future<PushState> turnOff() async {
    final endpoint = await _disable();
    if (endpoint.isNotEmpty) {
      await _call({'action': 'unsubscribe', 'endpoint': endpoint});
    }
    return PushState.off;
  }

  Future<void> saveDaysBefore(int days) =>
      _call({'action': 'settings', 'days_before': days});

  /// Sends a test notification to this owner's devices.
  Future<void> test() => _call({'action': 'test'});
}

/// A readable message for a failed notifications request.
String pushErrorMessage(Object error) {
  if (error is FunctionException) {
    final details = error.details;
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    if (error.status == 0 || error.status == 404) {
      return 'Notifications are not set up on the server yet '
          '(deploy the push-notifications function).';
    }
    return 'Notifications are unavailable right now (error ${error.status}).';
  }
  if (error is StateError) return error.message;
  return 'Could not change notifications. Check your connection and try again.';
}
