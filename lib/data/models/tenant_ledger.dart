import 'billing_snapshot.dart';
import 'expense_model.dart';
import 'payment_model.dart';
import 'tenant_model.dart';

/// Something the tenant is expected to pay soon: a month's rent, or a
/// monthly extra ([extra] set) such as parking.
class UpcomingPayment {
  final String month;
  final DateTime dueDate;
  final double amount;
  final MonthlyExtra? extra;
  const UpcomingPayment(
      {required this.month,
      required this.dueDate,
      required this.amount,
      this.extra});

  bool get isRent => extra == null;
  String get label => extra?.label ?? 'Rent';
}

double _money(double value) => (value * 100).roundToDouble() / 100;

/// A tenant's rent, month by month, using the same rules as invoices and
/// Financials ([BillingSnapshot]): prorated move-in and check-out months,
/// monthly discounts and discounts given with payments.
class TenantLedger {
  final TenantModel tenant;

  /// Newest month first, from this month (or the check-out month) back to
  /// the move-in month.
  final List<BillingSnapshot> months;

  /// Rent payments, newest first.
  final List<PaymentModel> payments;

  /// Extra payments (parking, electricity…), newest first. Never rent.
  final List<PaymentModel> extras;

  /// Money returned to the tenant (usually the deposit at check-out).
  final List<ExpenseModel> refunds;
  final DateTime now;

  TenantLedger._(this.tenant, this.months, this.payments, this.extras,
      this.refunds, this.now);

  factory TenantLedger.build({
    required TenantModel tenant,
    required List<PaymentModel> payments,
    List<ExpenseModel> expenses = const [],
    DateTime? now,
  }) {
    final clock = now ?? DateTime.now();
    final mine = payments.where((p) => p.tenantId == tenant.tenantId).toList()
      ..sort((a, b) => b.paidDate.compareTo(a.paidDate));
    final own = mine.where((p) => !p.isExtra).toList();
    final last = !tenant.active && tenant.checkoutDate != null
        ? tenant.checkoutDate!
        : clock;
    final months = <BillingSnapshot>[];
    var month = DateTime(last.year, last.month);
    final first = DateTime(tenant.joiningDate.year, tenant.joiningDate.month);
    // Payments recorded for a later month still show (paid in advance).
    final latestPaid = own
        .map((p) => DateTime.tryParse('${p.paymentMonth}-01'))
        .whereType<DateTime>()
        .fold<DateTime>(month, (a, b) => b.isAfter(a) ? b : a);
    month = latestPaid;
    while (!month.isBefore(first)) {
      months.add(BillingSnapshot(
          tenant: tenant,
          month: '${month.year}-${month.month.toString().padLeft(2, '0')}',
          buildingName: '',
          roomName: '',
          payments: own));
      month = DateTime(month.year, month.month - 1);
    }
    return TenantLedger._(
      tenant,
      months,
      own,
      mine.where((p) => p.isExtra).toList(),
      expenses
          .where((e) =>
              e.tenantId == tenant.tenantId &&
              e.expenseType == ExpenseType.refund)
          .toList(),
      clock,
    );
  }

  DateTime get _today => DateTime(now.year, now.month, now.day);

  double _sum(Iterable<double> values) =>
      _money(values.fold(0.0, (total, v) => total + v));

  /// Rent charged so far, after discounts.
  double get rentCharged => _sum(months.map((m) => m.rent));

  /// Money received for rent.
  double get paid => _sum(payments.map((p) => p.amount));

  /// Rent waived (monthly discount and discounts given with payments).
  double get discounts => _sum(months.map((m) => m.discount));

  /// Rent still to pay, over every month.
  double get owed => _sum(months.map((m) => m.due));

  /// Rent past its due day and unpaid.
  double get overdue =>
      _sum(months.where((m) => _today.isAfter(m.dueDate)).map((m) => m.due));

  /// Paid above the rent of the months it was recorded for.
  double get credit => _sum(months.map((m) => m.credit));

  /// Months with rent still to pay, oldest first.
  List<BillingSnapshot> get openMonths =>
      months.where((m) => m.due > 0.005).toList().reversed.toList();

  /// The oldest month whose due day has passed while unpaid, if any.
  BillingSnapshot? get oldestOverdue =>
      openMonths.where((m) => _today.isAfter(m.dueDate)).firstOrNull;

  double get refunded => _sum(refunds.map((e) => e.amount));

  /// Deposit still held: the advance less anything returned.
  double get depositHeld =>
      _money((tenant.advanceAmount - refunded).clamp(0, double.infinity));

  /// Money received for extras such as parking or electricity.
  double get extrasReceived => _sum(extras.map((p) => p.amount));

  /// Extra money already received for [label] in [month].
  double extraReceived(String label, String month) => _sum(extras
      .where((p) =>
          p.paymentMonth == month &&
          p.label.toLowerCase() == label.trim().toLowerCase())
      .map((p) => p.amount));

  /// Rent and monthly extras still to pay from this month through the next
  /// [months] - 1 months, soonest first (rent before extras on the same day).
  /// Months already paid, or after check-out, are left out. Earlier unpaid
  /// months are in [openMonths], not here.
  List<UpcomingPayment> upcoming({int months = 3}) {
    if (!tenant.active) return const [];
    final result = <UpcomingPayment>[];
    for (var i = 0; i < months; i++) {
      final date = DateTime(now.year, now.month + i);
      final month = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      final bill = BillingSnapshot(
          tenant: tenant,
          month: month,
          buildingName: '',
          roomName: '',
          payments: payments);
      // Not living here that month (moved in later or checking out before).
      if (bill.fullRent <= 0) continue;
      if (bill.due > 0.005) {
        result.add(UpcomingPayment(
            month: month, dueDate: bill.dueDate, amount: _money(bill.due)));
      }
      for (final extra in tenant.monthlyExtras) {
        if (!extra.appliesTo(month)) continue;
        final left = _money(extra.amount - extraReceived(extra.label, month));
        if (left > 0.005) {
          result.add(UpcomingPayment(
              month: month, dueDate: bill.dueDate, amount: left, extra: extra));
        }
      }
    }
    // Stable: rent stays ahead of extras due the same day.
    return result..sort((a, b) => a.dueDate.compareTo(b.dueDate));
  }

  /// The last month in the [upcoming] window whose rent is fully paid ahead,
  /// when every month in it is paid; null otherwise.
  String? paidAheadThrough({int months = 3}) {
    if (!tenant.active) return null;
    String? last;
    for (var i = 0; i < months; i++) {
      final date = DateTime(now.year, now.month + i);
      final month = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      final bill = BillingSnapshot(
          tenant: tenant,
          month: month,
          buildingName: '',
          roomName: '',
          payments: payments);
      if (bill.fullRent <= 0) break;
      if (bill.due > 0.005) return null;
      last = month;
    }
    return last;
  }
}
