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
    expect(find.text('AED 1,400'), findsWidgets); // collected and profit
    expect(find.textContaining('Rent due: AED 3,000', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('Outstanding: AED 1,600', findRichText: true),
        findsOneWidget);
    expect(find.textContaining('47% of this month'), findsOneWidget);

    if (_now.day > 1) {
      expect(find.textContaining('OVERDUE · 1 · AED 1,000'), findsOneWidget);
      expect(find.textContaining('Overdue since'), findsOneWidget);
    }
    await reach('Paid AED 400 of AED 1,000');
    expect(find.textContaining('PARTIALLY PAID · 1 · AED 600'), findsOneWidget);
    expect(find.text('AED 600'), findsOneWidget); // left to pay
    await reach('Paid in full');
    expect(find.textContaining('PAID · 1 · AED 1,000'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
