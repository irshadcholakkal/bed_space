import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/room_expenses_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  final deleted = <String>[];
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
  @override
  void add(ManagementEvent event) {
    if (event is DeleteExpense) deleted.add(event.expenseId);
  }
}

RoomModel _room(String id, String number, {String? parent}) => RoomModel(
    roomId: id,
    buildingId: 'b1',
    roomNumber: number,
    parentRoomId: parent,
    totalCapacity: 2,
    lowerBedsCount: 1,
    upperBedsCount: 1,
    lowerBedRent: 1000,
    upperBedRent: 800,
    utilityCostMonthly: 0);

void main() {
  final now = DateTime.now();
  final thisMonth = DateTime(now.year, now.month);
  final lastMonth = DateTime(now.year, now.month - 1);
  String key(DateTime d) => DateFormat('yyyy-MM').format(d);
  final rooms = [
    _room('r1', '101'),
    _room('r1a', 'A', parent: 'r1'),
    _room('r2', '102'),
  ];
  final tenants = [
    for (final (id, room) in [('t1', 'r1'), ('t2', 'r1a'), ('t3', 'r2')])
      TenantModel(
          tenantId: id,
          tenantName: 'Tenant $id',
          phone: '050',
          buildingId: 'b1',
          roomId: room,
          bedId: 'bed$id',
          rentAmount: 1000,
          advanceAmount: 0,
          joiningDate: DateTime(2024),
          rentDueDay: 1,
          active: true),
  ];
  final data = ManagementLoaded(
    buildings: [
      BuildingModel(
          buildingId: 'b1', buildingName: 'Palm', address: '', totalRooms: 2)
    ],
    rooms: rooms,
    tenants: tenants,
    payments: [
      PaymentModel(
          tenantId: 't1',
          amount: 1000,
          paymentMonth: key(thisMonth),
          paidDate: thisMonth),
      PaymentModel(
          tenantId: 't2',
          amount: 800,
          paymentMonth: key(thisMonth),
          paidDate: thisMonth),
      PaymentModel(
          tenantId: 't1',
          amount: 1000,
          paymentMonth: key(lastMonth),
          paidDate: lastMonth),
      // Another room: never counted here.
      PaymentModel(
          tenantId: 't3',
          amount: 5000,
          paymentMonth: key(thisMonth),
          paidDate: thisMonth),
    ],
    expenses: [
      ExpenseModel(
          id: 'e1',
          roomId: 'r1a',
          expenseType: ExpenseType.maintenance,
          amount: 300,
          date: thisMonth,
          description: 'Fix AC'),
      ExpenseModel(
          id: 'e2',
          roomId: 'r1',
          expenseType: ExpenseType.sewa,
          amount: 200,
          date: lastMonth),
    ],
  );

  Future<_Bloc> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bloc = _Bloc(data);
    addTearDown(bloc.close);
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
        value: bloc,
        child: MaterialApp(home: RoomExpensesScreen(room: rooms.first))));
    await tester.pump();
    return bloc;
  }

  for (final size in [const Size(360, 1600), const Size(1280, 1400)]) {
    testWidgets('month, year and all-time totals at $size', (tester) async {
      await pump(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Income & expenses'), findsOneWidget);
      // This month: 1,000 + 800 in, 300 out, subroom included.
      expect(find.text('د.إ 1,800'), findsOneWidget);
      expect(find.text('د.إ 1,500'), findsOneWidget);
      expect(find.text('83% margin'), findsOneWidget);
      expect(find.text('Fix AC'), findsWidgets);

      await tester.tap(find.text('All time'));
      await tester.pump();
      expect(find.text('د.إ 2,800'), findsOneWidget);
      expect(find.text('د.إ 500'), findsWidgets);
      await tester.tap(find.text('Month'));
      await tester.pump();
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pump();
      expect(find.text(DateFormat('MMMM yyyy').format(lastMonth)),
          findsOneWidget);
      expect(find.text('د.إ 800'), findsOneWidget, reason: '1,000 − 200');
    });
  }

  testWidgets('filter transactions and delete an expense', (tester) async {
    final bloc = await pump(tester, const Size(400, 1600));

    await tester.tap(find.text('Income 2'));
    await tester.pump();
    expect(find.text('Tenant t1'), findsOneWidget);
    expect(find.text('Fix AC'), findsNothing);

    await tester.tap(find.text('Expenses 1'));
    await tester.pump();
    expect(find.text('Tenant t1'), findsNothing);

    await tester.tap(find.byTooltip('Expense actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete expense'));
    await tester.pumpAndSettle();
    expect(find.text('Delete this expense?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(bloc.deleted, ['e1']);
    expect(find.text('Expense deleted.'), findsOneWidget);
  });
}
