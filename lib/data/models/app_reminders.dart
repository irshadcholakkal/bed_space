import 'package:intl/intl.dart';

import '../services/subscription_service.dart';
import 'booking_model.dart';
import 'building_model.dart';
import 'month_financials.dart';
import 'payment_model.dart';
import 'room_model.dart';
import 'tenant_model.dart';
import '../services/app_currency.dart';

/// What a reminder is about.
enum ReminderKind {
  rentOverdue,
  rentPartial,
  rentDueToday,
  rentDueSoon,
  moveIn,
  moveInPassed,
  paymentFailed,
  trialEnding,
  planEnding,
  googleReconnect,
}

/// How soon the owner should act.
enum ReminderLevel { urgent, soon, info }

/// One item in the notification centre.
class AppReminder {
  /// Stable across app runs, so "read" survives; a new situation (e.g. the
  /// rent becomes overdue) gets a new id and shows as unread again.
  final String id;
  final ReminderKind kind;
  final ReminderLevel level;
  final String title;
  final String body;
  final DateTime date;

  /// Where tapping it goes.
  final String? route;

  /// For rent reminders: who, and which month (for WhatsApp reminders).
  final TenantModel? tenant;
  final String? month;

  const AppReminder({
    required this.id,
    required this.kind,
    required this.level,
    required this.title,
    required this.body,
    required this.date,
    this.route,
    this.tenant,
    this.month,
  });

  bool get isRent => tenant != null;
}

String _money(double value) => value == value.roundToDouble()
    ? AppCurrency.format(value)
    : AppCurrency.format(value, decimals: true);

String _monthKey(DateTime date) => DateFormat('yyyy-MM').format(date);

/// Everything that needs the owner's attention, most urgent first.
///
/// Rent uses the same rules as Financials ([MonthFinancials]): this month and
/// last month are checked, so a rent left unpaid from last month still shows.
List<AppReminder> buildReminders({
  required List<TenantModel> tenants,
  required List<PaymentModel> payments,
  required List<RoomModel> rooms,
  required List<BuildingModel> buildings,
  List<BookingModel> bookings = const [],
  AccountAccess? access,
  bool googleReconnect = false,
  int daysBefore = 3,
  DateTime? now,
}) {
  final clock = now ?? DateTime.now();
  final today = DateTime(clock.year, clock.month, clock.day);
  final day = DateFormat('d MMM');
  final reminders = <AppReminder>[];

  if (googleReconnect) {
    reminders.add(AppReminder(
      id: 'google-reconnect',
      kind: ReminderKind.googleReconnect,
      level: ReminderLevel.urgent,
      title: 'Reconnect Google',
      body: 'Changes are saved on this device but are not syncing to your '
          'spreadsheet until you reconnect.',
      date: today,
      route: '/settings',
    ));
  }

  // Rent: last month first, so its overdue items come before this month's.
  for (final period in [
    DateTime(today.year, today.month - 1),
    DateTime(today.year, today.month),
  ]) {
    final month = _monthKey(period);
    final isCurrent = period.month == today.month && period.year == today.year;
    final summary = MonthFinancials.build(
      month: month,
      tenants: tenants,
      payments: payments,
      rooms: rooms,
      buildings: buildings,
      expenses: const [],
      bookings: bookings,
      now: clock,
    );
    final monthName = DateFormat('MMMM').format(period);
    for (final rent in summary.tenants) {
      final tenantId = rent.tenant.tenantId ?? rent.tenant.tenantName;
      final where = rent.roomNumber == null || rent.roomNumber == 'Unknown'
          ? ''
          : ' · ${rent.roomNumber}';
      final daysLeft = rent.dueDate.difference(today).inDays;
      AppReminder rentReminder(ReminderKind kind, ReminderLevel level,
              String title, String body) =>
          AppReminder(
            id: '${kind.name}/$tenantId/$month',
            kind: kind,
            level: level,
            title: title,
            body: body,
            date: rent.dueDate,
            route: '/tenants/${Uri.encodeComponent(tenantId)}/rent-balance',
            tenant: rent.tenant,
            month: month,
          );
      switch (rent.status) {
        case PaymentStatus.paid:
          break;
        case PaymentStatus.overdue:
          reminders.add(rentReminder(
              ReminderKind.rentOverdue,
              ReminderLevel.urgent,
              'Rent overdue · ${rent.tenant.tenantName}',
              '${_money(rent.balance)} for $monthName, due '
                  '${day.format(rent.dueDate)}$where'));
        case PaymentStatus.partial when rent.isLate(clock):
          reminders.add(rentReminder(
              ReminderKind.rentPartial,
              ReminderLevel.urgent,
              'Rent partly paid · ${rent.tenant.tenantName}',
              '${_money(rent.balance)} still to pay for $monthName '
                  '(paid ${_money(rent.paidAmount)} of '
                  '${_money(rent.rentAmount)})$where'));
        case PaymentStatus.partial || PaymentStatus.upcoming:
          if (!isCurrent || daysLeft < 0 || daysLeft > daysBefore) break;
          reminders.add(rentReminder(
              daysLeft == 0
                  ? ReminderKind.rentDueToday
                  : ReminderKind.rentDueSoon,
              daysLeft == 0 ? ReminderLevel.soon : ReminderLevel.info,
              daysLeft == 0
                  ? 'Rent due today · ${rent.tenant.tenantName}'
                  : 'Rent due ${daysLeft == 1 ? 'tomorrow' : 'in $daysLeft days'}'
                      ' · ${rent.tenant.tenantName}',
              '${_money(rent.balance)} for $monthName, due '
              '${day.format(rent.dueDate)}$where'));
      }
    }
  }

  final roomNames = {for (final r in rooms) r.roomId: r.displayName(rooms)};
  for (final booking in bookings) {
    if (booking.status != BookingStatus.reserved) continue;
    final moveIn = BookingModel.day(booking.moveInDate);
    final days = moveIn.difference(today).inDays;
    final where = roomNames[booking.roomId] == null
        ? ''
        : ' · ${roomNames[booking.roomId]}';
    if (days < 0) {
      reminders.add(AppReminder(
        id: 'move-in-passed/${booking.bookingId}',
        kind: ReminderKind.moveInPassed,
        level: ReminderLevel.soon,
        title: 'Booking not checked in · ${booking.tenantName}',
        body: 'Move-in was ${day.format(moveIn)}. Check them in or cancel '
            'the booking to free the bed$where.',
        date: moveIn,
        route: '/bookings',
      ));
    } else if (days <= 1) {
      reminders.add(AppReminder(
        id: 'move-in/${booking.bookingId}/$days',
        kind: ReminderKind.moveIn,
        level: ReminderLevel.info,
        title: '${booking.tenantName} moves in '
            '${days == 0 ? 'today' : 'tomorrow'}',
        body: 'Booked bed$where. Check them in when they arrive.',
        date: moveIn,
        route: '/bookings',
      ));
    }
  }

  if (access != null) {
    final local = access.accessUntil.toLocal();
    final until = DateTime(local.year, local.month, local.day);
    final left = until.difference(today).inDays;
    if (access.inGrace && access.graceUntil != null) {
      final grace = access.graceUntil!.toLocal();
      reminders.add(AppReminder(
        id: 'payment-failed/${_monthKey(grace)}',
        kind: ReminderKind.paymentFailed,
        level: ReminderLevel.urgent,
        title: 'Membership payment failed',
        body: 'Update your card before ${day.format(grace)} or the workspace '
            'pauses. Your data stays safe.',
        date: grace,
        route: '/billing',
      ));
    } else if (!access.subscribed &&
        access.paidUntil == null &&
        left >= 0 &&
        left <= 3) {
      reminders.add(AppReminder(
        id: 'trial-ending/${_monthKey(until)}-${until.day}',
        kind: ReminderKind.trialEnding,
        level: ReminderLevel.soon,
        title: left == 0
            ? 'Free trial ends today'
            : 'Free trial ends in $left day${left == 1 ? '' : 's'}',
        body: 'Subscribe to keep using your workspace after '
            '${day.format(until)}.',
        date: until,
        route: '/billing',
      ));
    } else if ((access.cancelAtPeriodEnd || !access.subscribed) &&
        access.paidUntil != null &&
        left >= 0 &&
        left <= 7) {
      reminders.add(AppReminder(
        id: 'plan-ending/${_monthKey(until)}-${until.day}',
        kind: ReminderKind.planEnding,
        level: ReminderLevel.soon,
        title:
            'Membership ends ${left == 0 ? 'today' : 'on ${day.format(until)}'}',
        body: 'It will not renew. Renew to keep using the workspace.',
        date: until,
        route: '/billing',
      ));
    }
  }

  reminders.sort((a, b) {
    final byLevel = a.level.index.compareTo(b.level.index);
    return byLevel != 0 ? byLevel : a.date.compareTo(b.date);
  });
  return reminders;
}
