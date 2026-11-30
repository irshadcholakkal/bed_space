import 'package:bed_space/data/models/billing_snapshot.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/month_financials.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:flutter_test/flutter_test.dart';

TenantModel tenant(String id,
        {double rent = 1000,
        int dueDay = 5,
        DateTime? joined,
        DateTime? checkout}) =>
    TenantModel(
        tenantId: id,
        tenantName: 'Tenant $id',
        phone: '',
        buildingId: 'b',
        roomId: 'r',
        bedId: 'bed-$id',
        rentAmount: rent,
        advanceAmount: 0,
        joiningDate: joined ?? DateTime(2026, 1, 1),
        checkoutDate: checkout,
        rentDueDay: dueDay,
        active: checkout == null);

PaymentModel pay(String id, double amount, {String month = '2026-11'}) =>
    PaymentModel(
        tenantId: id,
        amount: amount,
        paymentMonth: month,
        paidDate: DateTime(2026, 11, 3));

MonthFinancials build(List<TenantModel> tenants, List<PaymentModel> payments,
        {DateTime? now, List<ExpenseModel> expenses = const []}) =>
    MonthFinancials.build(
        month: '2026-11',
        tenants: tenants,
        payments: payments,
        rooms: const [],
        buildings: const [],
        expenses: expenses,
        now: now ?? DateTime(2026, 11, 10));

PaymentStatus statusOf(MonthFinancials m, String id) =>
    m.tenants.singleWhere((t) => t.tenant.tenantId == id).status;

void main() {
  test('each tenant lands in the right group', () {
    final m = build([
      tenant('paid'),
      tenant('part'),
      tenant('late', dueDay: 5),
      tenant('soon', dueDay: 25),
      tenant('extra'),
    ], [
      pay('paid', 600),
      pay('paid', 400),
      pay('part', 300),
      pay('extra', 1200),
      pay('late', 999, month: '2026-10'), // another month does not count
    ]);
    expect(statusOf(m, 'paid'), PaymentStatus.paid);
    expect(statusOf(m, 'part'), PaymentStatus.partial);
    expect(statusOf(m, 'late'), PaymentStatus.overdue);
    expect(statusOf(m, 'soon'), PaymentStatus.upcoming);
    expect(statusOf(m, 'extra'), PaymentStatus.paid);
  });

  test('unpaid rent is only overdue after its due day', () {
    final t = [tenant('a', dueDay: 10)];
    expect(statusOf(build(t, [], now: DateTime(2026, 11, 9)), 'a'),
        PaymentStatus.upcoming);
    expect(statusOf(build(t, [], now: DateTime(2026, 11, 10, 22)), 'a'),
        PaymentStatus.upcoming); // due today
    expect(statusOf(build(t, [], now: DateTime(2026, 11, 11)), 'a'),
        PaymentStatus.overdue);
    // A past month that was never paid is overdue.
    expect(statusOf(build(t, [], now: DateTime(2026, 12, 2)), 'a'),
        PaymentStatus.overdue);
  });

  test('totals add up and match the cards', () {
    final m = build([
      tenant('a'),
      tenant('b'),
      tenant('c'),
    ], [
      pay('a', 1000),
      pay('b', 250.5),
      pay('c', 1300), // 300 extra
      pay('booking-1', 200), // booking deposit
    ], expenses: [
      ExpenseModel(
          roomId: 'r',
          expenseType: ExpenseType.maintenance,
          amount: 150,
          date: DateTime(2026, 11, 4)),
      ExpenseModel(
          roomId: 'r',
          expenseType: ExpenseType.refund,
          amount: 100,
          date: DateTime(2026, 11, 5)),
      ExpenseModel(
          roomId: 'r',
          expenseType: ExpenseType.maintenance,
          amount: 999,
          date: DateTime(2026, 10, 30)), // other month
    ]);
    expect(m.expected, 3000);
    expect(m.collected, 2750.5);
    expect(m.rentCollected, 2250.5); // the extra 300 is not rent this month
    expect(m.outstanding, 749.5);
    expect(m.expected - m.rentCollected, m.outstanding);
    expect(m.expenses, 150);
    expect(m.refunds, 100);
    expect(m.netRevenue, 2650.5);
    expect(m.profit, 2500.5);
    expect(m.progress, closeTo(0.75, 0.001));
    final c = m.tenants.singleWhere((t) => t.tenant.tenantId == 'c');
    expect(c.credit, 300);
    expect(c.balance, 0);
  });

  test('rounding never leaves a fully paid tenant as partly paid', () {
    final m = build([tenant('a', rent: 0.3)], [pay('a', 0.1), pay('a', 0.2)]);
    expect(statusOf(m, 'a'), PaymentStatus.paid);
    expect(m.outstanding, 0);
  });

  test('move-ins and check-outs are prorated, never above the rent', () {
    // A full 31-day month is exactly the rent, not 31/30 of it.
    expect(
        BillingSnapshot.rentForMonth(
            tenant('a', joined: DateTime(2026, 12, 1)), DateTime(2026, 12)),
        1000);
    expect(
        BillingSnapshot.rentForMonth(
            tenant('a', joined: DateTime(2026, 11, 16)), DateTime(2026, 11)),
        closeTo(500, 0.01));
    final m = build([
      tenant('gone', checkout: DateTime(2026, 10, 31)),
      tenant('left', checkout: DateTime(2026, 11, 15)),
      tenant('future', joined: DateTime(2026, 12, 1)),
    ], []);
    // Not here this month and nothing paid: left out, not shown as "Paid".
    expect(m.tenants.map((t) => t.tenant.tenantId), ['left']);
    expect(m.expected, 500);
  });

  test('a monthly discount lowers the rent owed, prorated in part months', () {
    final full = tenant('a').copyWith(monthlyDiscount: 100);
    expect(BillingSnapshot.rentForMonth(full, DateTime(2026, 11)), 900);
    expect(BillingSnapshot.fullRentForMonth(full, DateTime(2026, 11)), 1000);
    // Joined on the 16th of a 30-day month: 15 days of 30.
    final half = tenant('b', joined: DateTime(2026, 11, 16))
        .copyWith(monthlyDiscount: 100);
    expect(BillingSnapshot.rentForMonth(half, DateTime(2026, 11)),
        closeTo(450, 0.001));
  });

  test('a discount given with a payment settles rent without counting as cash',
      () {
    final m = build([
      tenant('a'),
      tenant('b').copyWith(monthlyDiscount: 200),
    ], [
      PaymentModel(
          tenantId: 'a',
          amount: 900,
          discount: 100,
          paymentMonth: '2026-11',
          paidDate: DateTime(2026, 11, 3)),
      pay('b', 500),
    ]);
    final a = m.tenants.singleWhere((t) => t.tenant.tenantId == 'a');
    final b = m.tenants.singleWhere((t) => t.tenant.tenantId == 'b');
    expect([a.status, a.rentAmount, a.discount, a.balance],
        [PaymentStatus.paid, 900, 100, 0]);
    expect([b.status, b.rentAmount, b.fullRent, b.discount, b.balance],
        [PaymentStatus.partial, 800, 1000, 200, 300]);
    expect(m.collected, 1400); // money only
    expect(m.expected, 1700); // rent after discounts
    expect(m.discounts, 300);
    expect(m.outstanding, 300);
  });

  test('discounts are read from and written to the sheet columns', () {
    final p = PaymentModel.fromJson({
      'tenant_id': 'a',
      'amount': '900',
      'payment_month': '2026-11',
      'paid_date': '2026-11-03',
      'discount': '100',
    });
    expect([p.discount, p.settled, p.toJson()['discount']], [100, 1000, 100]);
    expect(PaymentModel.fromJson({'discount': ''}).discount, 0);
    final t = TenantModel.fromJson({'monthly_discount': '150'});
    expect([t.monthlyDiscount, t.toJson()['monthly_discount']], [150, 150]);
    expect(TenantModel.fromJson({}).monthlyDiscount, 0);
  });
}
