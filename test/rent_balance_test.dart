import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_history.dart';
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
  test('legacy stays require an unambiguous name and phone match', () {
    final selected = _tenant().copyWith(customerId: 'customer-a');
    final legacy = _tenant().copyWith(
        tenantId: 'old',
        tenantName: ' Ravi  Kumar ',
        phone: '+971 50 000 0000');
    final noPhone = _tenant().copyWith(tenantId: 'no-phone', phone: '');
    final distinct =
        _tenant().copyWith(tenantId: 'different', phone: '0501111111');
    TenantHistory history(List<TenantModel> tenants) =>
        TenantHistory.forCustomer(
            selected: selected, tenants: tenants, bookings: const []);

    expect(history([selected, legacy, noPhone, distinct]).records.keys,
        unorderedEquals(['t1', 'old']));
    final otherCustomer =
        _tenant().copyWith(tenantId: 'other', customerId: 'customer-b');
    expect(history([selected, legacy, otherCustomer]).records.keys, ['t1']);
  });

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
        {Size size = const Size(400, 1400),
        double text = 1,
        ManagementLoaded? data}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bloc = _Bloc(
          data ?? ManagementLoaded(tenants: [_tenant()], payments: payments));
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
      // Profile header: who, status, how to reach them, key facts.
      expect(find.byKey(const ValueKey('tenant-name')), findsOneWidget);
      expect(find.byKey(const ValueKey('tenant-status')), findsOneWidget);
      expect(find.text('Call'), findsOneWidget);
      expect(find.text('WhatsApp'), findsOneWidget);
      expect(find.text('Moved in'), findsOneWidget);
      expect(find.text('16 Sep 2026'), findsOneWidget);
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

    testWidgets('history shows dated rooms, payments and refunds across stays',
        (tester) async {
      TenantLocation location(String id, String label, DateTime start) =>
          TenantLocation(
              buildingId: 'b',
              roomId: id,
              bedId: 'bed-$id',
              buildingName: 'Palm Residence',
              roomName: label,
              bedName: 'Lower bed 1',
              startedOn: start);
      final previous = _tenant(joined: DateTime(2026, 6, 1), deposit: 200)
          .copyWith(
              tenantId: 'previous',
              customerId: 'customer',
              roomId: 'a',
              bedId: 'bed-a',
              active: false,
              checkoutDate: DateTime(2026, 6, 30),
              roomHistory: [location('a', 'Room 101', DateTime(2026, 6, 1))]);
      final current = _tenant().copyWith(
          customerId: 'customer',
          roomId: 'c',
          bedId: 'bed-c',
          roomHistory: [
            location('b', 'Room 202', DateTime(2026, 9, 16)),
            location('c', 'Room 303', DateTime(2026, 10, 18)),
          ]);
      final similarContact =
          _tenant().copyWith(tenantId: 'stranger', customerId: 'stranger');
      final booking = BookingModel(
          bookingId: previous.tenantId!,
          customerId: 'customer',
          tenantName: previous.tenantName,
          phone: previous.phone,
          buildingId: previous.buildingId,
          roomId: previous.roomId,
          bedId: previous.bedId,
          moveInDate: previous.joiningDate,
          rentAmount: 1000,
          advanceAmount: 200,
          rentPaid: 425,
          paymentDate: DateTime(2026, 5, 28),
          rentDueDay: 5,
          status: BookingStatus.checkedIn);
      final extra = PaymentModel(
          tenantId: 't1',
          label: 'Parking',
          amount: 80,
          paidDate: DateTime(2026, 11, 8),
          paymentMonth: '2026-11');
      final unrelated = PaymentModel(
          tenantId: 'stranger',
          amount: 999,
          paidDate: DateTime(2026, 11, 9),
          paymentMonth: '2026-11');
      await pump(tester, [],
          size: const Size(400, 1700),
          data: ManagementLoaded(tenants: [
            current,
            previous,
            similarContact
          ], bookings: [
            booking
          ], payments: [
            booking.rentPayment!,
            extra,
            unrelated
          ], expenses: [
            ExpenseModel(
                roomId: 'a',
                tenantId: 'previous',
                expenseType: ExpenseType.refund,
                amount: 150,
                date: DateTime(2026, 6, 30)),
          ]));

      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();

      expect(find.text('Room history'), findsOneWidget);
      expect(find.textContaining('2 stays · with you since 1 Jun 2026'),
          findsOneWidget);
      expect(find.text('Now'), findsOneWidget); // only the current room
      expect(find.text('Room 303'), findsOneWidget);
      expect(find.textContaining('From 18 Oct 2026'), findsOneWidget);
      expect(find.textContaining('16 Sep 2026 – 18 Oct 2026'), findsOneWidget);
      expect(find.text('Room 101'), findsOneWidget);
      expect(find.textContaining('1 Jun 2026 – 30 Jun 2026'), findsOneWidget);
      expect(find.text('Payment history'), findsOneWidget);
      expect(find.text('Rent payment · AED 425'), findsOneWidget);
      expect(find.text('Parking · AED 80'), findsOneWidget);
      expect(find.text('Refund · AED 150'), findsOneWidget);
      expect(find.text('Deposit · AED 200'), findsOneWidget);
      expect(find.textContaining('8 Nov 2026'), findsOneWidget);
      expect(find.textContaining('28 May 2026'), findsNWidgets(2));
      expect(find.textContaining('AED 999'), findsNothing);
      expect(tester.getTopLeft(find.text('Parking · AED 80')).dy,
          lessThan(tester.getTopLeft(find.text('Refund · AED 150')).dy));
      expect(tester.takeException(), isNull);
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
      await tester.tap(find.text('History'));
      await tester.pumpAndSettle();
      expect(find.text('Room history'), findsOneWidget);
      expect(find.textContaining('Room assignment date not recorded'),
          findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
