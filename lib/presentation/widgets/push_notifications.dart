import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../../data/services/push_service.dart';
import '../../data/services/reminder_store.dart';
import '../theme/app_theme.dart';

/// Shared state for the push switch: what this device can do and whether
/// it is on.
mixin _PushControl<T extends StatefulWidget> on State<T> {
  PushService get service;
  PushState? state;
  bool busy = false;

  Future<void> refreshState() async {
    final next = await service.state();
    if (mounted) setState(() => state = next);
  }

  Future<void> toggle(bool on) async {
    setState(() => busy = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final next = on
          ? await service.turnOn(daysBefore: ReminderStore.daysBefore.value)
          : await service.turnOff();
      if (!mounted) return;
      setState(() => state = next);
      messenger?.showSnackBar(SnackBar(
          content: Text(switch (next) {
        PushState.on => 'Notifications are on for this device.',
        PushState.denied =>
          'Notifications are blocked. Allow them for this site in your browser settings.',
        PushState.off when on => 'Notifications were not allowed.',
        _ => 'Notifications are off for this device.',
      })));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(pushErrorMessage(error))));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

/// Settings rows: push on/off, how early to remind, and a test.
class PushNotificationSettings extends StatefulWidget {
  final PushService? service;
  const PushNotificationSettings({super.key, this.service});

  @override
  State<PushNotificationSettings> createState() =>
      _PushNotificationSettingsState();
}

class _PushNotificationSettingsState extends State<PushNotificationSettings>
    with _PushControl {
  @override
  late final PushService service = widget.service ?? PushService();

  @override
  void initState() {
    super.initState();
    ReminderStore.load();
    refreshState();
  }

  Future<void> _setDays(int days) async {
    await ReminderStore.setDaysBefore(days);
    if (state == PushState.on) {
      try {
        await service.saveDaysBefore(days);
      } catch (_) {
        // The in-app reminders already use it; the server retries next time.
      }
    }
  }

  Future<void> _test() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      await service.test();
      messenger?.showSnackBar(const SnackBar(
          content: Text('Test sent. It should arrive in a few seconds.')));
    } catch (error) {
      messenger?.showSnackBar(SnackBar(content: Text(pushErrorMessage(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = state;
    final subtitle = switch (current) {
      null => 'Checking…',
      PushState.on => 'A daily summary at 9 AM: rent due and overdue, '
          'bookings and membership.',
      PushState.off =>
        'Off. Turn on to get reminders even when the app is closed.',
      PushState.denied =>
        'Blocked in this browser. Allow notifications for this site, then try again.',
      PushState.needsInstall => 'On iPhone or iPad: tap Share, then Add to '
          'Home Screen, and open Bedspace from there.',
      PushState.unsupported =>
        'Not available in this browser. Reminders still show in the app.',
    };
    return Column(mainAxisSize: MainAxisSize.min, children: [
      SwitchListTile.adaptive(
        secondary: const Icon(CupertinoIcons.bell),
        title: const Text('Phone notifications'),
        subtitle: Text(subtitle),
        value: current == PushState.on,
        onChanged: busy ||
                current == null ||
                current == PushState.unsupported ||
                current == PushState.needsInstall
            ? null
            : toggle,
      ),
      ValueListenableBuilder<int>(
        valueListenable: ReminderStore.daysBefore,
        builder: (context, days, _) => ListTile(
          leading: const Icon(CupertinoIcons.calendar_badge_plus),
          title: const Text('Remind before rent is due'),
          trailing: DropdownButton<int>(
            value: days,
            underline: const SizedBox(),
            items: [
              for (final value in const [0, 1, 2, 3, 5, 7])
                DropdownMenuItem(
                    value: value,
                    child: Text(value == 0
                        ? 'On the day'
                        : '$value day${value == 1 ? '' : 's'} before')),
            ],
            onChanged: (value) => value == null ? null : _setDays(value),
          ),
        ),
      ),
      if (current == PushState.on)
        ListTile(
          leading: const Icon(CupertinoIcons.paperplane),
          title: const Text('Send a test notification'),
          onTap: _test,
        ),
    ]);
  }
}

/// Invitation at the top of the Notifications page, shown until push is on.
class PushInvite extends StatefulWidget {
  final PushService? service;
  const PushInvite({super.key, this.service});

  @override
  State<PushInvite> createState() => _PushInviteState();
}

class _PushInviteState extends State<PushInvite> with _PushControl {
  @override
  late final PushService service = widget.service ?? PushService();

  @override
  void initState() {
    super.initState();
    refreshState();
  }

  @override
  Widget build(BuildContext context) {
    final current = state;
    if (current == null ||
        current == PushState.on ||
        current == PushState.unsupported) {
      return const SizedBox.shrink();
    }
    final (text, canTurnOn) = switch (current) {
      PushState.needsInstall => (
          'To get these on your iPhone, tap Share, then Add to Home Screen, '
              'and open Bedspace from the Home Screen.',
          false
        ),
      PushState.denied => (
          'Notifications are blocked for this site. Allow them in your '
              'browser settings to get reminders on this device.',
          false
        ),
      _ => (
          'Get a daily summary on this device, even when the app is closed.',
          true
        ),
    };
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      padding: const EdgeInsets.fromLTRB(16, 12, 12, 12),
      decoration: BoxDecoration(
        color: AppTheme.primaryColor.withValues(alpha: .06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [
        const Icon(CupertinoIcons.bell_circle_fill,
            color: AppTheme.primaryColor, size: 28),
        const SizedBox(width: 12),
        Expanded(
            child: Text(text,
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textColor, height: 1.35))),
        if (canTurnOn) ...[
          const SizedBox(width: 8),
          FilledButton(
              onPressed: busy ? null : () => toggle(true),
              child: Text(busy ? 'Turning on…' : 'Turn on')),
        ],
      ]),
    );
  }
}
