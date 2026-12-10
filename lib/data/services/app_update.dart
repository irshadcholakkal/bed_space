/// App updates for the installed web app (PWA).
///
/// A new release installs in the background and waits. [AppUpdate.status]
/// says when one is ready; [AppUpdate.apply] switches to it (the page
/// reloads). A release marked required (`web/release.json` "force": true)
/// blocks the app until the person updates.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'app_update_bridge.dart';

enum UpdateState { idle, checking, available, updating, current, unavailable }

/// One release: its build ID, app version, notes and whether it is required.
@immutable
class AppRelease {
  final String version, appVersion;
  final bool force;
  final List<String> notes;
  const AppRelease(
      {this.version = '',
      this.appVersion = '',
      this.force = false,
      this.notes = const []});

  static AppRelease? fromJson(Object? json) => json is Map
      ? AppRelease(
          version: '${json['version'] ?? ''}',
          appVersion: '${json['app_version'] ?? ''}',
          force: json['force'] == true,
          notes: [
            for (final note in json['notes'] as List? ?? const [])
              if ('$note'.trim().isNotEmpty) '$note'.trim()
          ],
        )
      : null;

  /// "0.1.0 · 239855dc", or whichever part is known.
  String get label => [
        if (appVersion.isNotEmpty) appVersion,
        if (version.isNotEmpty)
          version.substring(0, version.length.clamp(0, 8)),
      ].join(' · ');
}

@immutable
class AppUpdateStatus {
  final UpdateState state;
  final AppRelease? current, available;
  const AppUpdateStatus(
      {this.state = UpdateState.idle, this.current, this.available});

  bool get busy =>
      state == UpdateState.checking || state == UpdateState.updating;

  /// A required update is ready: the app must update before going on.
  bool get mustUpdate =>
      available?.force == true &&
      (state == UpdateState.available || state == UpdateState.updating);

  static AppUpdateStatus parse(String json) {
    try {
      final data = jsonDecode(json) as Map;
      return AppUpdateStatus(
        state: UpdateState.values.asNameMap()['${data['state']}'] ??
            UpdateState.idle,
        current: AppRelease.fromJson(data['current']),
        available: AppRelease.fromJson(data['available']),
      );
    } catch (_) {
      return const AppUpdateStatus();
    }
  }
}

/// Result of [AppUpdate.check].
enum UpdateCheck { available, latest, offline, unavailable, failed }

class AppUpdate {
  AppUpdate._();

  static final status = ValueNotifier(const AppUpdateStatus());
  static bool _started = false;

  /// Starts listening to the web app's update events. Safe to call twice.
  static void start() {
    if (_started) return;
    _started = true;
    listenForUpdates((json) => status.value = AppUpdateStatus.parse(json));
  }

  static Future<UpdateCheck> check() async {
    final result = await checkForUpdate();
    return UpdateCheck.values.asNameMap()[result] ?? UpdateCheck.failed;
  }

  static Future<void> apply() async {
    status.value = AppUpdateStatus(
        state: UpdateState.updating,
        current: status.value.current,
        available: status.value.available);
    await applyUpdate();
  }
}
