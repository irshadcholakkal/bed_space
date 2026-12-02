import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/financial/financial_bloc.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/tenant_payments_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.now();
final _month = '${_now.year}-${_now.month.toString().padLeft(2, '0')}';

TenantModel _tenant(String id, String name, {int dueDay = 1}) => TenantModel(
    tenantId: id,
    tenantName: name,
    phone: '+971500000000',
    buildingId: 'b',
    roomId: 'r',
    bedId: 'bed-$id',
    rentAmount: 1000,
    advanceAmount: 0,
    joiningDate: DateTime(2025, 1, 1),
    // Due day 1 has passed (or is today) for any date this month.
    rentDueDay: dueDay,
    active: true);

class _Repository extends Fake implements ManagementRepository {
  @override
  Future<void> syncWithSheets() async {}

  @override
  Stream<Map<String, dynamic>> getAllDataStream() => Stream.value({
        'buildings': const <BuildingModel>[],
        'rooms': const <RoomModel>[],
        'tenants': [
          _tenant('1', 'Paid Person'),
          _tenant('2', 'Partial Person'),
          _tenant('3', 'Late Person'),
        ],
        'bookings': const <BookingModel>[],
        'payments': [
          PaymentModel(
              tenantId: '1',
              amount: 1000,
              paymentMonth: _month,
              paidDate: _now),
          PaymentModel(
              tenantId: '2', amount: 400, paymentMonth: _month, paidDate: _now),
        ],
        'expenses': const <ExpenseModel>[],
      });
}

void main() {
  testWidgets('Financials shows each group with correct amounts on a phone',
      (tester) async {
    tester.view.physicalSize = const Size(320, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(create: (_) => FinancialBloc(repository: _Repository())),
        BlocProvider(create: (_) => ManagementBloc(repository: _Repository())),
      ],
      child: const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(
                size: Size(320, 2400), textScaler: TextScaler.linear(1.3)),
            child: TenantPaymentsScreen()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    Future<void> reach(String text) =>
        tester.scrollUntilVisible(find.textContaining(text), 200,
            scrollable: find.byType(Scrollable).first);

    // Summary: every total comes from the same payments.
    String text(String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).data!;
    expect(text('financials-collected'), 'AED 1,400');
    expect(text('financials-expected'), 'of AED 3,000 due');
    expect(text('financials-outstanding'), 'AED 1,600 still to collect');
    expect(text('financials-profit'), 'AED 1,400');
    expect(find.text('47% collected'), findsOneWidget);

    if (_now.day > 1) {
      expect(find.text('Overdue · 1'), findsOneWidget);
      expect(find.textContaining('Overdue since'), findsOneWidget);
    }
    await reach('Paid AED 400 of AED 1,000');
    expect(find.text('Partially paid · 1'), findsOneWidget);
    expect(find.text('AED 600'), findsWidgets); // left to pay, section total
    await reach('Paid in full');
    expect(find.text('Paid · 1'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Tapping a tenant offers every action for them.
    await tester.tap(find.text('Partial Person'));
    await tester.pumpAndSettle();
    expect(find.text('Record payment'), findsOneWidget);
    expect(find.text('Send reminder'), findsOneWidget);
    expect(find.text('Invoice & receipts'), findsOneWidget);
    expect(find.text('Moved in'), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Recording a payment: a discount lowers the suggested amount, and the
    // sheet says what the payment does to the month.
    await tester.tap(find.text('Record payment'));
    await tester.pumpAndSettle();
    String field(String key) =>
        tester.widget<TextField>(find.byKey(ValueKey(key))).controller!.text;
    String outcome() => tester
        .widget<Text>(find.byKey(const ValueKey('payment-outcome')))
        .data!;
    expect(field('payment-amount'), '600');
    expect(outcome(), 'This settles the month in full');
    await tester.enterText(
        find.byKey(const ValueKey('payment-discount')), '100');
    await tester.pump();
    expect(field('payment-amount'), '500');
    expect(outcome(), 'This settles the month in full');
    await tester.enterText(find.byKey(const ValueKey('payment-amount')), '300');
    await tester.pump();
    expect(outcome(), 'AED 200 will still be left to pay');
    expect(find.text('Payment received on'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _busyMonthTests();
}

/// Twelve tenants who paid in full and one who paid part.
class _BusyRepository extends Fake implements ManagementRepository {
  static String name(int i) => 'Tenant ${i.toString().padLeft(2, '0')}';

  @override
  Future<void> syncWithSheets() async {}

  @override
  Stream<Map<String, dynamic>> getAllDataStream() => Stream.value({
        'buildings': const <BuildingModel>[],
        'rooms': const <RoomModel>[],
        'tenants': [
          for (var i = 1; i <= 12; i++) _tenant('$i', name(i)),
          _tenant('99', 'Partial Person'),
        ],
        'bookings': const <BookingModel>[],
        'payments': [
          for (var i = 1; i <= 12; i++)
            PaymentModel(
                tenantId: '$i',
                amount: 1000,
                paymentMonth: _month,
                paidDate: _now),
          PaymentModel(
              tenantId: '99',
              amount: 400,
              paymentMonth: _month,
              paidDate: _now),
        ],
        'expenses': const <ExpenseModel>[],
      });
}

void _busyMonthTests() {
  testWidgets('Long lists show 5 rows, then expand, filter and search',
      (tester) async {
    tester.view.physicalSize = const Size(400, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MultiBlocProvider(
      providers: [
        BlocProvider(
            create: (_) => FinancialBloc(repository: _BusyRepository())),
        BlocProvider(
            create: (_) => ManagementBloc(repository: _BusyRepository())),
      ],
      child: const MaterialApp(home: TenantPaymentsScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    int paidRows() => [
          for (var i = 1; i <= 12; i++)
            find.text(_BusyRepository.name(i)).evaluate().length
        ].fold(0, (a, b) => a + b);

    expect(find.text('Paid · 12'), findsOneWidget);
    expect(paidRows(), 5);
    expect(find.text('Show all 12'), findsOneWidget);

    await tester.tap(find.text('Show all 12'));
    await tester.pump();
    expect(paidRows(), 12);
    expect(find.text('Show less'), findsOneWidget);

    // A chip shows one list on its own.
    await tester.tap(find.byKey(const ValueKey('filter-partial')));
    await tester.pump();
    expect(find.text('Paid · 12'), findsNothing);
    expect(find.text('Partially paid · 1'), findsOneWidget);

    // Search narrows every list.
    await tester.tap(find.byKey(const ValueKey('filter-all')));
    await tester.enterText(
        find.byKey(const ValueKey('financials-search')), 'tenant 07');
    await tester.pump();
    expect(paidRows(), 1);
    expect(find.text('Partial Person'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
