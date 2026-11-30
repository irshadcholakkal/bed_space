import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../data/models/app_reminders.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/reminder_store.dart';
import '../../data/services/saas_service.dart';
import '../../data/services/subscription_service.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';

/// Builds the current reminders from the workspace data on this device and
/// the membership status, and rebuilds when either (or "read") changes.
class RemindersBuilder extends StatefulWidget {
  final Widget Function(
          BuildContext context, List<AppReminder> reminders, Set<String> seen)
      builder;

  /// Replaceable in tests; defaults to the membership saved on this device.
  final Future<AccountAccess?> Function()? loadAccess;
  const RemindersBuilder({super.key, required this.builder, this.loadAccess});

  @override
  State<RemindersBuilder> createState() => _RemindersBuilderState();
}

class _RemindersBuilderState extends State<RemindersBuilder> {
  AccountAccess? _access;

  @override
  void initState() {
    super.initState();
    ReminderStore.load();
    final load = widget.loadAccess ??
        (SaasService.configured ? SubscriptionService.cachedAccess : null);
    load?.call().then((value) {
      if (mounted) setState(() => _access = value);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) => ValueListenableBuilder<int>(
          valueListenable: ReminderStore.daysBefore,
          builder: (context, days, _) => ValueListenableBuilder<Set<String>>(
            valueListenable: ReminderStore.seen,
            builder: (context, seen, _) {
              final data = state is ManagementLoaded ? state : null;
              final reminders = buildReminders(
                tenants: data?.tenants ?? const [],
                payments: data?.payments ?? const [],
                rooms: data?.rooms ?? const [],
                buildings: data?.buildings ?? const [],
                bookings: data?.bookings ?? const [],
                access: _access,
                googleReconnect:
                    SaasService.configured &&
                    (GoogleAuthService.needsReconnect ||
                        GoogleAuthService.renewalStuck),
                daysBefore: days,
              );
              return widget.builder(context, reminders, seen);
            },
          ),
        ),
      );
}

/// App-bar bell with the number of unread reminders.
class NotificationBell extends StatelessWidget {
  final Future<AccountAccess?> Function()? loadAccess;
  const NotificationBell({super.key, this.loadAccess});

  @override
  Widget build(BuildContext context) => RemindersBuilder(
        loadAccess: loadAccess,
        builder: (context, reminders, seen) {
          final unread = reminders.where((r) => !seen.contains(r.id)).toList();
          final urgent =
              unread.any((reminder) => reminder.level == ReminderLevel.urgent);
          return IconButton(
            tooltip: unread.isEmpty
                ? 'Notifications'
                : 'Notifications, ${unread.length} unread',
            onPressed: () => context.push('/notifications'),
            icon: Badge(
              isLabelVisible: unread.isNotEmpty,
              backgroundColor:
                  urgent ? AppTheme.errorColor : AppTheme.primaryColor,
              label: Text(unread.length > 99 ? '99+' : '${unread.length}'),
              child: Icon(unread.isEmpty
                  ? CupertinoIcons.bell
                  : CupertinoIcons.bell_fill),
            ),
          );
        },
      );
}

/// Icon and colour for each level of urgency.
(IconData, Color) reminderLook(AppReminder reminder) => switch (reminder.kind) {
      ReminderKind.rentOverdue || ReminderKind.rentPartial => (
          CupertinoIcons.exclamationmark_circle_fill,
          AppTheme.errorColor
        ),
      ReminderKind.rentDueToday => (CupertinoIcons.clock_fill, Colors.orange),
      ReminderKind.rentDueSoon => (
          CupertinoIcons.calendar,
          AppTheme.primaryColor
        ),
      ReminderKind.moveIn => (
          CupertinoIcons.person_crop_circle_badge_plus,
          AppTheme.primaryColor
        ),
      ReminderKind.moveInPassed => (
          CupertinoIcons.person_crop_circle_badge_exclam,
          Colors.orange
        ),
      ReminderKind.paymentFailed => (
          CupertinoIcons.creditcard_fill,
          AppTheme.errorColor
        ),
      ReminderKind.trialEnding || ReminderKind.planEnding => (
          CupertinoIcons.hourglass,
          Colors.orange
        ),
      ReminderKind.googleReconnect => (
          CupertinoIcons.arrow_2_circlepath,
          AppTheme.errorColor
        ),
    };
