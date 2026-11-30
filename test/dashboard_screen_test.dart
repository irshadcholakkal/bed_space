import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/dashboard/dashboard_bloc.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/dashboard_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

final _now = DateTime.now();
final _today = DateTime(_now.year, _now.month, _now.day);
final _month = '${_now.year}-${_now.month.toString().padLeft(2, '0')}';
final _lastDay = DateTime(_now.year, _now.month + 1, 0).day;

TenantModel _tenant(String id, String name,
        {int dueDay = 1, DateTime? checkout}) =>
    TenantModel(
        tenantId: id,
        tenantName: name,
        phone: '0500000000',
        buildingId: 'b',
        roomId: 'r',
        bedId: 'bed-$id',
        rentAmount: 1000,
        advanceAmount: 0,
        joiningDate: DateTime(2025, 1, 1),
        rentDueDay: dueDay,
        checkoutDate: checkout,
        active: true);

class _Repository extends Fake implements ManagementRepository {
  final Map<String, dynamic> data;
  _Repository(this.data);
  @override
  Stream<Map<String, dynamic>> getAllDataStream() => Stream.value(data);
  @override
  Future<void> syncWithSheets() async {}
}

Map<String, dynamic> _data({bool busy = true}) => {
      'buildings': [
        BuildingModel(
            buildingId: 'b', buildingName: 'Palm', address: '', totalRooms: 1)
      ],
      'rooms': [
        RoomModel.fromJson({
          'room_id': 'r',
          'building_id': 'b',
          'room_number': '101',
          'available': 'TRUE'
        })
      ],
      'beds': [
        for (final id in ['paid', 'late', 'leaving', 'free', 'booked'])
          BedModel(
              bedId: 'bed-$id',
              roomId: 'r',
              bedType: BedType.lower,
              status: id == 'free' || id == 'booked'
                  ? BedStatus.vacant
                  : BedStatus.occupied),
      ],
      'tenants': busy
          ? [
              _tenant('paid', 'Zara Paid'),
              // Due day 1 has passed for any date after the 1st.
              _tenant('late', 'Amir Late'),
              _tenant('leaving', 'Mona Leaving',
                  dueDay: _lastDay,
                  checkout: _today.add(const Duration(days: 3))),
            ]
          : [_tenant('paid', 'Zara Paid')],
      'payments': [
        PaymentModel(
            tenantId: 'paid',
            amount: 1000,
            paymentMonth: _month,
            paidDate: _today),
      ],
      'expenses': [
        ExpenseModel(
            roomId: 'r',
            expenseType: ExpenseType.other,
            amount: 200,
            date: _today),
      ],
      'bookings': busy
          ? [
              BookingModel(
                  bookingId: 'k',
                  tenantName: 'Nina New',
                  phone: '0501',
                  buildingId: 'b',
                  roomId: 'r',
                  bedId: 'bed-booked',
                  moveInDate: _today.add(const Duration(days: 5)),
                  rentAmount: 1000,
                  advanceAmount: 0,
                  rentPaid: 0,
                  paymentDate: _today,
                  rentDueDay: 1),
            ]
          : const <BookingModel>[],
    };

Future<void> _pump(WidgetTester tester, Size size,
    {bool busy = true, double text = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final repository = _Repository(_data(busy: busy));
  final dashboard = DashboardBloc(repository: repository)
    ..add(const DashboardLoadRequested());
  final management = ManagementBloc(repository: repository);
  addTearDown(dashboard.close);
  addTearDown(management.close);
  await tester.pumpWidget(Provider<ManagementRepository>.value(
    value: repository,
    child: MultiBlocProvider(
      providers: [
        BlocProvider.value(value: dashboard),
        BlocProvider.value(value: management),
      ],
      child: MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(size: size, textScaler: TextScaler.linear(text)),
          child: const DashboardScreen(),
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 50));
}

String _text(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(ValueKey(key))).data!;

void main() {
  for (final (size, text) in [
    (const Size(360, 2400), 1.3),
    (const Size(1440, 1400), 1.0),
  ]) {
    testWidgets('dashboard shows rent, to-dos and occupancy at $size',
        (tester) async {
      await _pump(tester, size, text: text);
      expect(tester.takeException(), isNull);

      // Quick actions.
      expect(find.text('Add tenant'), findsOneWidget);
      expect(find.text('Book a bed'), findsOneWidget);
      expect(find.text('Add expense'), findsOneWidget);

      // Rent this month: one of three paid.
      expect(_text(tester, 'dashboard-collected'), 'AED 1,000');
      expect(find.text('1 of 3 tenants paid'), findsOneWidget);
      expect(_text(tester, 'dashboard-outstanding'), 'AED 2,000 left');

      // To do: who is late, leaving and arriving.
      if (_now.day > 1) {
        expect(find.byKey(const ValueKey('todo-overdue')), findsOneWidget);
        expect(find.textContaining('Amir Late'), findsOneWidget);
      }
      expect(find.text('1 checking out soon'), findsOneWidget);
      expect(find.text('1 moving in soon'), findsOneWidget);
      expect(find.textContaining('Nina New'), findsOneWidget);

      // Occupancy: 3 of 5 beds occupied, 1 booked, 1 free.
      expect(_text(tester, 'dashboard-occupancy'), '60%');
      expect(find.text('3 of 5 beds'), findsOneWidget);
      expect(find.textContaining('See 1 free bed'), findsOneWidget);

      // Money: 1,000 in, 200 spent, 800 profit.
      expect(_text(tester, 'dashboard-spent'), 'AED 200');
      expect(_text(tester, 'dashboard-profit'), 'AED 800');
      expect(find.text('Your property'), findsOneWidget);
    });
  }

  testWidgets('a quiet day says all caught up', (tester) async {
    await _pump(tester, const Size(390, 2000), busy: false);
    expect(find.byKey(const ValueKey('todo-clear')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
