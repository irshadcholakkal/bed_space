import 'dart:math' as math;

import 'package:intl/intl.dart';

import 'billing_snapshot.dart';
import 'booking_model.dart';
import 'building_model.dart';
import 'expense_model.dart';
import 'payment_model.dart';
import 'room_model.dart';
import 'tenant_model.dart';

/// Where a tenant's rent for the month stands.
/// - [paid]: the month's rent is fully paid (or more).
/// - [partial]: some of it is paid.
/// - [overdue]: nothing paid and the due day has passed.
/// - [upcoming]: nothing paid yet, but the due day has not passed.
enum PaymentStatus { paid, partial, overdue, upcoming }

/// Amounts are rounded to fils so 0.1 + 0.2 never shows as "partially paid".
double _money(double value) => (value * 100).roundToDouble() / 100;

class TenantPaymentStatus {
  final TenantModel tenant;
  final double paidAmount;

  /// Rent to be paid in money this month, after discounts.
  final double rentAmount;

  /// Rent before discounts, and the discounts given (monthly and one-off).
  final double fullRent;
  final double discount;
  final PaymentStatus status;
  final DateTime? paidDate;
  final DateTime dueDate;
  final String? roomNumber;
  final String? buildingName;

  TenantPaymentStatus({
    required this.tenant,
    required this.paidAmount,
    required this.rentAmount,
    this.fullRent = 0,
    this.discount = 0,
    required this.status,
    required this.dueDate,
    this.paidDate,
    this.roomNumber,
    this.buildingName,
  });

  /// Still to pay this month; never negative.
  double get balance => math.max(0, _money(rentAmount - paidAmount));

  /// Paid above this month's rent.
  double get credit => math.max(0, _money(paidAmount - rentAmount));

  /// A part-payment whose due day has passed.
  bool isLate(DateTime now) =>
      balance > 0 && DateTime(now.year, now.month, now.day).isAfter(dueDate);
}

/// Everything the Financials page shows for one month. All totals come from
/// the same payments, so they always add up.
class MonthFinancials {
  final String month;
  final List<TenantPaymentStatus> tenants;

  /// Rent due this month (prorated for move-ins and check-outs).
  final double expected;

  /// All money received for this month, including booking deposits.
  final double collected;

  /// Rent received, counting each tenant up to their rent (for the progress).
  final double rentCollected;

  /// Rent still unpaid this month.
  final double outstanding;
  final double expenses;
  final double refunds;
  final List<ExpenseModel> monthExpenses;
  final Map<String, double> roomTotals;

  /// Rent waived this month: monthly discounts plus one-off discounts.
  final double discounts;

  const MonthFinancials({
    required this.month,
    required this.tenants,
    required this.expected,
    required this.collected,
    required this.rentCollected,
    required this.outstanding,
    required this.expenses,
    required this.refunds,
    required this.monthExpenses,
    required this.roomTotals,
    this.discounts = 0,
  });

  /// Collected minus refunds given back.
  double get netRevenue => _money(collected - refunds);

  /// Collected minus expenses and refunds.
  double get profit => _money(collected - expenses - refunds);

  /// Share of this month's rent already received, 0 to 1.
  double get progress =>
      expected <= 0 ? 0 : (rentCollected / expected).clamp(0.0, 1.0);

  List<TenantPaymentStatus> withStatus(PaymentStatus status) =>
      tenants.where((t) => t.status == status).toList();

  static MonthFinancials build({
    required String month,
    required List<TenantModel> tenants,
    required List<PaymentModel> payments,
    required List<RoomModel> rooms,
    required List<BuildingModel> buildings,
    required List<ExpenseModel> expenses,
    List<BookingModel> bookings = const [],
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final roomNames = {for (final r in rooms) r.roomId!: r.displayName(rooms)};
    final buildingNames = {
      for (final b in buildings) b.buildingId!: b.buildingName
    };
    final monthPayments = payments
        .where((p) => p.paymentMonth == month && p.amount.isFinite)
        .toList();

    final statuses = <TenantPaymentStatus>[];
    for (final tenant in tenants) {
      final bill = BillingSnapshot(
          tenant: tenant,
          month: month,
          buildingName: '',
          roomName: '',
          payments: monthPayments);
      final rent = _money(bill.rent);
      final paid = _money(bill.paid);
      // Not living here this month and nothing paid: nothing to show.
      if (bill.fullRent <= 0 && paid <= 0) continue;
      final status = paid >= rent
          ? PaymentStatus.paid
          : paid > 0
              ? PaymentStatus.partial
              : DateTime(today.year, today.month, today.day)
                      .isAfter(bill.dueDate)
                  ? PaymentStatus.overdue
                  : PaymentStatus.upcoming;
      statuses.add(TenantPaymentStatus(
        tenant: tenant,
        paidAmount: paid,
        rentAmount: rent,
        fullRent: _money(bill.fullRent),
        discount: _money(bill.discount),
        status: status,
        dueDate: bill.dueDate,
        paidDate: bill.payments.isEmpty
            ? null
            : bill.payments
                .map((p) => p.paidDate)
                .reduce((a, b) => a.isAfter(b) ? a : b),
        roomNumber: roomNames[tenant.roomId] ?? 'Unknown',
        buildingName: buildingNames[tenant.buildingId] ?? 'Unknown',
      ));
    }
    // Most urgent first within each group: earliest due, then by name.
    statuses.sort((a, b) {
      final byDue = a.dueDate.compareTo(b.dueDate);
      return byDue != 0
          ? byDue
          : a.tenant.tenantName
              .toLowerCase()
              .compareTo(b.tenant.tenantName.toLowerCase());
    });

    final owners = <String, String>{
      for (final booking in bookings) booking.bookingId: booking.roomId,
      for (final tenant in tenants)
        if (tenant.tenantId != null) tenant.tenantId!: tenant.roomId,
    };
    final roomTotals = <String, double>{};
    for (final payment in monthPayments) {
      final room = owners[payment.tenantId] ?? 'Unknown';
      roomTotals[room] = _money((roomTotals[room] ?? 0) + payment.amount);
    }

    final monthExpenses = expenses
        .where((e) => DateFormat('yyyy-MM').format(e.date) == month)
        .toList();
    double sum(Iterable<double> values) =>
        _money(values.fold(0.0, (total, v) => total + v));

    return MonthFinancials(
      month: month,
      tenants: statuses,
      expected: sum(statuses.map((t) => t.rentAmount)),
      collected: sum(monthPayments.map((p) => p.amount)),
      rentCollected:
          sum(statuses.map((t) => math.min(t.paidAmount, t.rentAmount))),
      outstanding: sum(statuses.map((t) => t.balance)),
      expenses: sum(monthExpenses
          .where((e) => e.expenseType != ExpenseType.refund)
          .map((e) => e.amount)),
      refunds: sum(monthExpenses
          .where((e) => e.expenseType == ExpenseType.refund)
          .map((e) => e.amount)),
      monthExpenses: monthExpenses,
      roomTotals: roomTotals,
      discounts: sum(statuses.map((t) => t.discount)),
    );
  }
}
