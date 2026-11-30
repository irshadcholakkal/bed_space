import 'package:bed_space/presentation/widgets/add_tenant_form.dart';
import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/dashboard/dashboard_bloc.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/rooms_screen.dart';
import 'package:bed_space/presentation/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends Fake implements ManagementRepository {
  @override
  Stream<Map<String, dynamic>> getAllDataStream() => Stream.value({
        'buildings': _data.buildings,
        'rooms': _data.rooms,
        'beds': _data.beds,
        'tenants': _data.tenants,
        'bookings': _data.bookings,
        'payments': _data.payments,
        'expenses': _data.expenses,
      });
}

class _Bloc extends ManagementBloc {
  _Bloc() : super(repository: _Repository()) {
    emit(_data);
  }
}

RoomModel _room(String id, String number,
        {String building = 'a', String? parent, bool available = true}) =>
    RoomModel.fromJson({
      'room_id': id,
      'building_id': building,
      'room_number': number,
      'parent_room_id': parent,
      'available': available ? 'TRUE' : 'FALSE',
      'lower_bed_rent': 500,
      'upper_bed_rent': 450,
    });

BedModel _bed(String id, String room,
        {BedType type = BedType.lower, BedStatus status = BedStatus.vacant}) =>
    BedModel(bedId: id, roomId: room, bedType: type, status: status);

final _data = ManagementLoaded(
  buildings: [
    BuildingModel(
        buildingId: 'a',
        buildingName: 'Al Nahda Residence',
        address: 'Sharjah',
        totalRooms: 6),
    BuildingModel(
        buildingId: 'b',
        buildingName: 'Marina Residence',
        address: 'Dubai',
        totalRooms: 1),
  ],
  rooms: [
    _room('main', '101'),
    _room('sub', 'A', parent: 'main'),
    _room('marina', '201', building: 'b'),
    _room('full', '102'),
    _room('reserved', '103'),
    _room('stale', '104'),
    _room('closed', '105', available: false),
    _room('closed-child', 'B', parent: 'closed'),
  ],
  beds: [
    _bed('lower', 'main'),
    _bed('upper', 'main', type: BedType.upper),
    _bed('occupied', 'main', status: BedStatus.occupied),
    _bed('sub', 'sub', type: BedType.upper),
    _bed('marina', 'marina'),
    _bed('full', 'full', status: BedStatus.occupied),
    _bed('reserved', 'reserved'),
    _bed('stale', 'stale'),
    _bed('closed', 'closed'),
    _bed('closed-child', 'closed-child'),
  ],
  tenants: [
    TenantModel.fromJson(
        {'tenant_id': 'active', 'bed_id': 'stale', 'active': 'TRUE'})
  ],
  bookings: [
    BookingModel(
        bookingId: 'booking',
        tenantName: 'Booked tenant',
        phone: '050123',
        buildingId: 'a',
        roomId: 'reserved',
        bedId: 'reserved',
        moveInDate: DateTime(2030),
        rentAmount: 500,
        advanceAmount: 0,
        rentPaid: 0,
        paymentDate: DateTime(2026),
        rentDueDay: 1)
  ],
);

void main() {
  test('dashboard availability counts all eligible rooms once', () async {
    final bloc = DashboardBloc(repository: _Repository());
    bloc.add(const DashboardLoadRequested());
    final result = await bloc.stream
        .firstWhere((state) => state is DashboardLoaded) as DashboardLoaded;
    expect(result.availableRooms, 3);
    expect(result.vacantBeds, 4);
    await bloc.close();
  });

  Future<void> pumpAvailable(WidgetTester tester,
      {Size size = const Size(390, 844), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bloc = _Bloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
        value: bloc,
        child: MaterialApp(
            theme: AppTheme.theme,
            builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(textScale)),
                child: child!),
            home: const RoomsScreen(filter: 'available'))));
    await tester.pumpAndSettle();
  }

  for (final (size, textScale) in const [
    (Size(320, 640), 1.0),
    (Size(390, 844), 1.0),
    (Size(740, 360), 1.0),
    (Size(1440, 900), 1.0),
    (Size(320, 640), 1.5),
  ]) {
    testWidgets(
        'available view lists every free bed with its actions at $size, $textScale x text',
        (tester) async {
      await pumpAvailable(tester, size: size, textScale: textScale);
      expect(
          tester
              .widget<ChoiceChip>(
                  find.widgetWithText(ChoiceChip, 'Available (3)'))
              .selected,
          isTrue);
      expect(find.text('3 spaces · 4 free to rent now'), findsOneWidget);
      // Full, reserved, occupied-by-tenant and closed spaces are left out.
      for (final id in [
        'full',
        'reserved',
        'stale',
        'closed',
        'closed-child'
      ]) {
        expect(find.byKey(ValueKey('available-room-$id')), findsNothing);
      }
      final scrollable = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(
          find.byKey(const ValueKey('free-bed-marina')), 200,
          scrollable: scrollable);
      expect(find.text('Room 201'), findsOneWidget);
      for (final button
          in find.widgetWithText(FilledButton, 'Add tenant').evaluate()) {
        expect(tester.getSize(find.byWidget(button.widget)).height,
            greaterThanOrEqualTo(48));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('bed type filter and empty state lead back to free beds',
      (tester) async {
    await pumpAvailable(tester);
    expect(find.text('Lower bed 1'), findsWidgets);
    expect(find.text('AED 500'), findsWidgets);

    await tester.tap(find.text('Upper bed'));
    await tester.pumpAndSettle();
    expect(find.text('2 spaces · 2 free to rent now'), findsOneWidget);
    expect(find.text('Lower bed 1'), findsNothing);

    await tester.tap(find.text('Whole unit'));
    await tester.pumpAndSettle();
    expect(find.text('Nothing free matches'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pumpAndSettle();
    expect(find.text('3 spaces · 4 free to rent now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Add tenant opens the form for that exact bed', (tester) async {
    await pumpAvailable(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Add tenant').first);
    await tester.pumpAndSettle();
    final form = tester.widget<AddTenantForm>(find.byType(AddTenantForm));
    expect([form.buildingId, form.roomId], ['a', 'main']);
    expect(form.bedId, isNotNull);
    // The bed is already chosen, so the picker is collapsed.
    expect(find.text('Change'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an unknown filter in the link falls back to all rooms',
      (tester) async {
    final bloc = _Bloc();
    addTearDown(bloc.close);
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
        value: bloc,
        child: MaterialApp(
            theme: AppTheme.theme,
            home: const RoomsScreen(filter: 'nonsense'))));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'All (8)'))
            .selected,
        isTrue);
  });
}
