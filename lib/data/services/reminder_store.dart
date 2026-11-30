import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'saas_service.dart';

/// Which reminders the owner has already seen, kept on this device.
class ReminderStore {
  static String get _key =>
      'bedspace_seen_reminders_${SaasService.userId ?? 'local'}';
  static const _daysKey = 'bedspace_reminder_days_before';

  /// Changes whenever reminders are marked read, so badges update.
  static final ValueNotifier<Set<String>> seen = ValueNotifier({});
  static bool _loaded = false;

  /// Days before the due day to start reminding (shared with push).
  static final ValueNotifier<int> daysBefore = ValueNotifier(3);

  static Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      seen.value = (prefs.getStringList(_key) ?? const []).toSet();
      daysBefore.value = prefs.getInt(_daysKey) ?? 3;
    } catch (_) {
      // Storage can be unavailable (private browsing); reminders still work.
    }
  }

  /// Marks [ids] as read. Ids that no longer exist are dropped, so the
  /// list stays small.
  static Future<void> markRead(Iterable<String> ids,
      {Iterable<String>? current}) async {
    final next = {...seen.value, ...ids};
    if (current != null) next.retainAll(current.toSet());
    seen.value = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, next.toList());
    } catch (_) {}
  }

  static Future<void> setDaysBefore(int days) async {
    daysBefore.value = days;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_daysKey, days);
    } catch (_) {}
  }

  @visibleForTesting
  static void reset() {
    _loaded = false;
    seen.value = {};
    daysBefore.value = 3;
  }
}
