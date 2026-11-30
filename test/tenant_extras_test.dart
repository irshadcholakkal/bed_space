import 'package:bed_space/data/models/billing_snapshot.dart';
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

final _parking = MonthlyExtra(
    id: 'e1', label: 'Parking', amount: 100, fromMonth: '2026-11');

TenantModel _tenant(
        {List<MonthlyExtra> extras = const [],
        DateTime? checkout,
        bool active = true}) =>
    TenantModel(
        tenantId: 't1',
        tenantName: 'Ravi Kumar',
        phone: '+971500000000',
        buildingId: 'b',
        roomId: 'r',
        bedId: 'x',
        rentAmount: 1000,
        advanceAmount: 500,
        joiningDate: DateTime(2026, 9, 1),
        rentDueDay: 5,
        active: active,
        checkoutDate: checkout,
        monthlyExtras: extras);

PaymentModel _pay(double amount, String month, {String label = ''}) =>
    PaymentModel(
        paymentId: 'p$amount$month$label',
        tenantId: 't1',
        amount: amount,
        paymentMonth: month,
        paidDate: DateTime(2026, 11, 2),
        label: label);

final _rentPaid = [
  _pay(1000, '2026-09'),
  _pay(1000, '2026-10'),
  _pay(1000, '2026-11'),
];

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
  group('models', () {
    test('a labelled payment is an extra and keeps its label', () {
      final extra = _pay(150, '2026-11', label: ' Electricity ');
      expect(extra.isExtra, isTrue);
      expect(extra.label, 'Electricity');
      expect(extra.settled, 0);
      final copy = PaymentModel.fromJson(extra.toJson());
      expect(copy.label, 'Electricity');
      expect(PaymentModel.fromJson({'amount': '5'}).isExtra, isFalse,
          reason: 'older rows without a label are rent');
      expect(extra.copyWith(paymentId: 'new').label, 'Electricity');
    });

    test('monthly extras round-trip and skip unreadable entries', () {
      final stopped = _parking.copyWith(untilMonth: '2027-01');
      final text = MonthlyExtra.encode([_parking, stopped]);
      final back = MonthlyExtra.decode(text);
      expect(back.map((e) => e.untilMonth), [null, '2027-01']);
      expect(back.first.appliesTo('2026-10'), isFalse);
      expect(back.first.appliesTo('2030-01'), isTrue);
      expect(back.last.appliesTo('2027-02'), isFalse);
      expect(MonthlyExtra.decode('not json'), isEmpty);
      expect(MonthlyExtra.decode(''), isEmpty);
      expect(
          MonthlyExtra.decode(
              '[{"label":"","amount":5,"from":"2026-01"},{"label":"X","amount":-1,"from":"2026-01"}]'),
          isEmpty);
      final tenant =
          TenantModel.fromJson(_tenant(extras: [_parking]).toJson());
      expect(tenant.monthlyExtras.single.label, 'Parking');
    });

    test('extras never settle rent', () {
      final bill = BillingSnapshot(
          tenant: _tenant(),
          month: '2026-11',
          buildingName: '',
          roomName: '',
          payments: [_pay(1000, '2026-11', label: 'Deposit top-up')]);
      expect(bill.paid, 0);
      expect(bill.due, 1000);

      final ledger = TenantLedger.build(
          tenant: _tenant(),
          payments: [..._rentPaid, _pay(150, '2026-11', label: 'Water')],
          now: _now);
      expect(ledger.owed, 0);
      expect(ledger.paid, 3000);
      expect(ledger.extras.single.label, 'Water');
      expect(ledger.extrasReceived, 150);
    });
  });

  group('upcoming', () {
    test('lists next rent and monthly extras, soonest first', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(extras: [_parking]),
          payments: _rentPaid,
          now: _now);
      final items = ledger.upcoming();
      expect(items.map((i) => '${i.label} ${i.month}'), [
        'Parking 2026-11', // November rent is paid; parking is not
        'Rent 2026-12',
        'Parking 2026-12',
        'Rent 2027-01',
        'Parking 2027-01',
      ]);
      expect(items.first.dueDate, DateTime(2026, 11, 5));
      expect(items[1].amount, 1000);
    });

    test('a received extra drops out; a part payment leaves the rest', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(extras: [_parking]),
          payments: [
            ..._rentPaid,
            _pay(100, '2026-11', label: 'parking'),
            _pay(40, '2026-12', label: 'Parking'),
          ],
          now: _now);
      final parking = ledger.upcoming().where((i) => !i.isRent).toList();
      expect(parking.map((i) => (i.month, i.amount)),
          [('2026-12', 60.0), ('2027-01', 100.0)]);
    });

    test('rent paid ahead is left out and reported', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(),
          payments: [
            ..._rentPaid,
            _pay(1000, '2026-12'),
            _pay(1000, '2027-01'),
          ],
          now: _now);
      expect(ledger.upcoming(), isEmpty);
      expect(ledger.paidAheadThrough(), '2027-01');
    });

    test('stops at check-out and at an extra\'s last month', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(
              extras: [_parking.copyWith(untilMonth: '2026-12')],
              checkout: DateTime(2026, 12, 31)),
          payments: [..._rentPaid, _pay(100, '2026-11', label: 'Parking')],
          now: _now);
      expect(ledger.upcoming().map((i) => '${i.label} ${i.month}'),
          ['Rent 2026-12', 'Parking 2026-12']);
      expect(ledger.paidAheadThrough(), isNull);
    });

    test('checked-out tenants have nothing upcoming', () {
      final ledger = TenantLedger.build(
          tenant: _tenant(active: false, extras: [_parking]),
          payments: const [],
          now: _now);
      expect(ledger.upcoming(), isEmpty);
    });
  });

  group('screen', () {
    Future<_Bloc> pump(WidgetTester tester,
        {List<MonthlyExtra> extras = const [],
        List<PaymentModel>? payments,
        Size size = const Size(400, 1800)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final bloc = _Bloc(ManagementLoaded(
          tenants: [_tenant(extras: extras)],
          payments: payments ?? _rentPaid));
      addTearDown(bloc.close);
      await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
          value: bloc,
          child: MaterialApp(
              home: RentBalanceScreen(tenantId: 't1', clock: () => _now))));
      await tester.pump();
      return bloc;
    }

    testWidgets('shows upcoming rent, extras and extra payments',
        (tester) async {
      await pump(tester,
          extras: [_parking],
          payments: [..._rentPaid, _pay(75, '2026-11', label: 'Laundry')]);
      expect(tester.takeException(), isNull);
      expect(find.text('UPCOMING · next 3 months'), findsOneWidget);
      expect(find.text('Rent · December'), findsOneWidget);
      expect(find.text('Parking · November'), findsOneWidget);
      expect(find.text('Parking'), findsOneWidget, reason: 'monthly extras');
      expect(find.textContaining('a month · since Nov 2026'), findsOneWidget);
      // Payments sit below the profile header and months: scroll to them.
      await tester.dragUntilVisible(find.text('Laundry · for November'),
          find.byType(ListView).first, const Offset(0, -200));
      expect(find.text('Laundry · for November'), findsOneWidget);
      expect(find.text('Extras received'), findsOneWidget);
      expect(find.text('All paid up'), findsOneWidget,
          reason: 'the laundry payment is not rent');
    });

    testWidgets('records an extra payment with its label', (tester) async {
      final bloc = await pump(tester);
      await tester.tap(find.text('Extra payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Electricity'));
      await tester.pump();
      await tester.enterText(
          find.byWidgetPredicate((w) =>
              w is TextField && w.decoration?.labelText == 'Amount received'),
          '180');
      await tester.pump();
      expect(find.textContaining('Not counted as rent'), findsOneWidget);
      await tester.tap(find.text('Record extra payment'));
      await tester.pumpAndSettle();
      final payment = (bloc.events.single as AddPayment).payment;
      expect(payment.label, 'Electricity');
      expect(payment.amount, 180);
      expect(payment.paymentMonth, '2026-11');
    });

    testWidgets('refuses "Rent" as an extra name', (tester) async {
      final bloc = await pump(tester);
      await tester.tap(find.text('Extra payment'));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byWidgetPredicate((w) =>
              w is TextField && w.decoration?.labelText == 'What it is for'),
          'rent');
      await tester.enterText(
          find.byWidgetPredicate((w) =>
              w is TextField && w.decoration?.labelText == 'Amount received'),
          '10');
      await tester.tap(find.text('Record extra payment'));
      await tester.pump();
      expect(find.text('Use Record payment for rent.'), findsOneWidget);
      expect(bloc.events, isEmpty);
    });

    testWidgets('adds a monthly extra to the tenant', (tester) async {
      final bloc = await pump(tester);
      await tester.ensureVisible(find.text('Add monthly extra'));
      await tester.tap(find.text('Add monthly extra'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Parking'));
      await tester.enterText(
          find.byWidgetPredicate((w) =>
              w is TextField && w.decoration?.labelText == 'Every month'),
          '120');
      await tester.pump();
      await tester.tap(find.text('Add extra'));
      await tester.pumpAndSettle();
      final tenant = (bloc.events.single as UpdateTenant).tenant;
      final extra = tenant.monthlyExtras.single;
      expect((extra.label, extra.amount, extra.fromMonth),
          ('Parking', 120.0, '2026-11'));
    });

    testWidgets('stopping an extra keeps this month', (tester) async {
      final bloc = await pump(tester, extras: [_parking]);
      await tester.ensureVisible(find.byTooltip('Actions for Parking'));
      await tester.tap(find.byTooltip('Actions for Parking'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Stop'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Stop'));
      await tester.pumpAndSettle();
      final tenant = (bloc.events.single as UpdateTenant).tenant;
      expect(tenant.monthlyExtras.single.untilMonth, '2026-11');
    });

    testWidgets('fits a small phone with large text', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pump(tester,
          extras: [_parking],
          payments: [_pay(75, '2026-11', label: 'Laundry')],
          size: const Size(320, 2400));
      expect(tester.takeException(), isNull);
    });
  });
}
