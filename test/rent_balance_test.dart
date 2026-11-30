import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_ledger.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/rent_balance_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime(2026, 11, 20, 10);

TenantModel _tenant({DateTime? joined, int dueDay = 5, double deposit = 500}) =>
    TenantModel(
        tenantId: 't1',
        tenantName: 'Ravi Kumar',
        phone: '+971500000000',
        buildingId: 'b',
        roomId: 'r',
        bedId: 'x',
        rentAmount: 1000,
        advanceAmount: deposit,
        joiningDate: joined ?? DateTime(2026, 9, 16),
        rentDueDay: dueDay,
        active: true);

PaymentModel _pay(double amount, String month, {double discount = 0}) =>
    PaymentModel(
        paymentId: 'p$amount$month',
        tenantId: 't1',
        amount: amount,
        discount: discount,
        paymentMonth: month,
        paidDate: DateTime(2026, 11, 2));

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  final events = <ManagementEvent>[];
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
  @override
  void add(ManagementEvent event) => events.add(event);
}

void main() {
  group('ledger', () {
    test('months are prorated and add up with payments and discounts', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(),
          payments: [
            _pay(500, '2026-09'), // Sep: 15 days = 500
            _pay(800, '2026-10', discount: 200), // Oct settled with discount
            _pay(400, '2026-11'), // Nov part paid, due on the 5th
          ],
          now: _now);
      expect(
          ledger.months.map((m) => m.month), ['2026-11', '2026-10', '2026-09']);
      expect(ledger.rentCharged, 2300); // 500 + 800 + 1000
      expect(ledger.paid, 1700);
      expect(ledger.discounts, 200);
      expect(ledger.owed, 600);
      expect(ledger.overdue, 600);
      expect(ledger.oldestOverdue!.month, '2026-11');
      expect(ledger.credit, 0);
    });

    test('this month is not overdue before its due day', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(joined: DateTime(2026, 11, 1), dueDay: 25),
          payments: const [],
          now: _now);
      expect(ledger.owed, 1000);
      expect(ledger.overdue, 0);
      expect(ledger.oldestOverdue, isNull);
    });

    test('a returned deposit is not counted as rent owed', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(joined: DateTime(2026, 11, 1)),
          payments: [_pay(1000, '2026-11')],
          expenses: [
            ExpenseModel(
                roomId: 'r',
                tenantId: 't1',
                expenseType: ExpenseType.refund,
                amount: 500,
                date: _now),
          ],
          now: _now);
      expect(ledger.owed, 0);
      expect(ledger.refunded, 500);
      expect(ledger.depositHeld, 0);
    });

    test('a payment for next month shows as paid ahead', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(joined: DateTime(2026, 11, 1)),
          payments: [_pay(1000, '2026-11'), _pay(1000, '2026-12')],
          now: _now);
      expect(ledger.months.first.month, '2026-12');
      expect(ledger.owed, 0);
    });
  });

  group('screen', () {
    Future<_Bloc> pump(WidgetTester tester, List<PaymentModel> payments,
        {Size size = const Size(400, 1400), double text = 1}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bloc =
          _Bloc(ManagementLoaded(tenants: [_tenant()], payments: payments));
      addTearDown(bloc.close);
      await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
          value: bloc,
          child: MaterialApp(
              home: MediaQuery(
                  data: MediaQueryData(
                      size: size, textScaler: TextScaler.linear(text)),
                  child:
                      RentBalanceScreen(tenantId: 't1', clock: () => _now)))));
      await tester.pump();
      return bloc;
    }

    testWidgets('leads with what is owed and since when', (tester) async {
      await pump(tester, [_pay(500, '2026-09'), _pay(1000, '2026-10')]);
      expect(find.text('AED 1,000 to pay'), findsOneWidget);
      expect(find.text('AED 1,000 overdue since 5 Nov'), findsOneWidget);
      expect(find.text('Overdue'), findsOneWidget);
      expect(find.text('Deposit held'), findsOneWidget);
      expect(find.text('Record AED 1,000'), findsOneWidget);
      expect(find.text('Paid AED 500 of AED 500'), findsOneWidget);
    });

    testWidgets('all paid up', (tester) async {
      await pump(tester, [
        _pay(500, '2026-09'),
        _pay(1000, '2026-10'),
        _pay(1000, '2026-11'),
      ]);
      expect(find.text('All paid up'), findsOneWidget);
      expect(find.text('Remind'), findsNothing);
    });

    testWidgets('recording picks the oldest open month and its amount',
        (tester) async {
      final bloc = await pump(tester, [_pay(500, '2026-09')]);
      await tester.tap(find.text('Record payment').first);
      await tester.pumpAndSettle();
      // October is the oldest month with rent to pay.
      expect(
          tester
              .widget<ChoiceChip>(find.byKey(const ValueKey('month-2026-10')))
              .selected,
          isTrue);
      expect(
          tester
              .widget<TextField>(
                  find.widgetWithText(TextField, 'Amount received'))
              .controller!
              .text,
          '1000');
      // Pay November instead, partly.
      await tester.tap(find.byKey(const ValueKey('month-2026-11')));
      await tester.pump();
      await tester.enterText(
          find.widgetWithText(TextField, 'Amount received'), '600');
      await tester.pump();
      expect(find.text('November: AED 400 still to pay after this'),
          findsOneWidget);
      await tester
          .tap(find.widgetWithText(FilledButton, 'Record payment').last);
      await tester.pumpAndSettle();
      final payment = bloc.events.whereType<AddPayment>().single.payment;
      expect([payment.paymentMonth, payment.amount], ['2026-11', 600]);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      await pump(tester, [_pay(500, '2026-09')],
          size: const Size(320, 640), text: 1.5);
      expect(tester.takeException(), isNull);
    });
  });
}
