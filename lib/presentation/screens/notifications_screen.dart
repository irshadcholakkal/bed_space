import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../data/models/app_reminders.dart';
import '../../data/services/push_service.dart';
import '../../data/services/reminder_store.dart';
import '../../data/services/subscription_service.dart';
import '../theme/app_theme.dart';
import '../widgets/push_notifications.dart';
import '../widgets/reminders.dart';
import '../widgets/sharing_actions.dart';

/// The notification centre: what needs attention now and what is coming up.
class NotificationsScreen extends StatefulWidget {
  /// Replaceable in tests.
  final Future<AccountAccess?> Function()? loadAccess;
  final PushService? pushService;
  const NotificationsScreen({super.key, this.loadAccess, this.pushService});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  /// Unread when the page opened; they keep their "new" dot until the page
  /// closes, while the badge clears straight away.
  Set<String>? _newIds;

  void _markSeen(List<AppReminder> reminders, Set<String> seen) {
    if (_newIds != null) return;
    _newIds = {
      for (final r in reminders)
        if (!seen.contains(r.id)) r.id
    };
    if (_newIds!.isEmpty) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => ReminderStore.markRead(
        reminders.map((r) => r.id),
        current: reminders.map((r) => r.id)));
  }

  @override
  Widget build(BuildContext context) => RemindersBuilder(
        loadAccess: widget.loadAccess,
        builder: (context, reminders, seen) {
          _markSeen(reminders, seen);
          final now =
              reminders.where((r) => r.level == ReminderLevel.urgent).toList();
          final later =
              reminders.where((r) => r.level != ReminderLevel.urgent).toList();
          return Scaffold(
            backgroundColor: AppTheme.backgroundColor,
            appBar: AppBar(title: const Text('Notifications')),
            body: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                PushInvite(service: widget.pushService),
                if (reminders.isEmpty) const _AllCaughtUp(),
                if (now.isNotEmpty) ...[
                  _Header('Needs attention', now.length),
                  for (final reminder in now)
                    _ReminderTile(reminder,
                        isNew: _newIds?.contains(reminder.id) ?? false),
                ],
                if (later.isNotEmpty) ...[
                  _Header('Coming up', later.length),
                  for (final reminder in later)
                    _ReminderTile(reminder,
                        isNew: _newIds?.contains(reminder.id) ?? false),
                ],
              ],
            ),
          );
        },
      );
}

class _Header extends StatelessWidget {
  final String title;
  final int count;
  const _Header(this.title, this.count);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        child: Text('${title.toUpperCase()} · $count',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppTheme.secondaryTextColor)),
      );
}

class _AllCaughtUp extends StatelessWidget {
  const _AllCaughtUp();

  @override
  Widget build(BuildContext context) => const Padding(
        padding: EdgeInsets.fromLTRB(32, 64, 32, 0),
        child: Column(children: [
          Icon(CupertinoIcons.checkmark_seal_fill,
              size: 48, color: AppTheme.successColor),
          SizedBox(height: 12),
          Text("You're all caught up",
              style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textColor)),
          SizedBox(height: 6),
          Text(
              'Rent due or overdue, bookings and membership reminders will '
              'appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.secondaryTextColor)),
        ]),
      );
}

class _ReminderTile extends StatelessWidget {
  final AppReminder reminder;
  final bool isNew;
  const _ReminderTile(this.reminder, {required this.isNew});

  @override
  Widget build(BuildContext context) {
    final (icon, color) = reminderLook(reminder);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: reminder.route == null
              ? null
              : () => context.push(reminder.route!),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                radius: 18,
                backgroundColor: color.withValues(alpha: .12),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        if (isNew)
                          Container(
                            key: const ValueKey('new-dot'),
                            width: 8,
                            height: 8,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                                color: color, shape: BoxShape.circle),
                          ),
                        Expanded(
                          child: Text(reminder.title,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.textColor)),
                        ),
                      ]),
                      const SizedBox(height: 3),
                      Text(reminder.body,
                          style: const TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: AppTheme.secondaryTextColor)),
                      if (reminder.isRent)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                                foregroundColor: const Color(0xff128c7e),
                                padding: EdgeInsets.zero,
                                visualDensity: VisualDensity.compact),
                            icon: const Icon(CupertinoIcons.chat_bubble,
                                size: 16),
                            label: const Text('Remind on WhatsApp'),
                            onPressed: () => openTenantWhatsApp(
                                context, reminder.tenant!,
                                month: reminder.month),
                          ),
                        ),
                    ]),
              ),
              Padding(
                padding: const EdgeInsets.only(left: 4, top: 2),
                child: Text(DateFormat('d MMM').format(reminder.date),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.secondaryTextColor)),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
