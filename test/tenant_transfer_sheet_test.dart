import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/widgets/tenant_transfer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends Fake implements ManagementRepository {}

RoomModel room(String id, String building, String number,
        {bool available = true}) =>
    RoomModel(
        roomId: id,
        buildingId: building,
        roomNumber: number,
        available: available,
        totalCapacity: 4,
        lowerBedsCount: 2,
        upperBedsCount: 2,
        lowerBedRent: 800,
        upperBedRent: 650,
        utilityCostMonthly: 0);

BedModel bed(String id, String roomId, BedType type,
        {BedStatus status = BedStatus.vacant}) =>
    BedModel(bedId: id, roomId: roomId, bedType: type, status: status);

final tenant = TenantModel(
    tenantId: 't1',
    tenantName: 'Amir',
    phone: '',
    buildingId: 'b1',
    roomId: 'r1',
    bedId: 'r1-l1',
    rentAmount: 800,
    advanceAmount: 0,
    joiningDate: DateTime(2026),
    rentDueDay: 1,
    active: true);

class _Management extends ManagementBloc {
  final events = <ManagementEvent>[];
  _Management() : super(repository: _Repository()) {
    emit(ManagementLoaded(
      buildings: [
        BuildingModel(
            buildingId: 'b1',
            buildingName: 'Marina',
            address: '',
            totalRooms: 2),
        BuildingModel(
            buildingId: 'b2',
            buildingName: 'Deira',
            address: '',
            totalRooms: 2),
      ],
      rooms: [
        room('r1', 'b1', '101'),
        room('r2', 'b1', '102'),
        room('r3', 'b2', '201'),
        room('r4', 'b2', '202', available: false),
      ],
      beds: [
        bed('r1-l1', 'r1', BedType.lower, status: BedStatus.occupied),
        bed('r1-u1', 'r1', BedType.upper),
        bed('r2-l1', 'r2', BedType.lower),
        bed('r2-l2', 'r2', BedType.lower),
        bed('r2-u1', 'r2', BedType.upper),
        bed('r3-l1', 'r3', BedType.lower),
        bed('r3-u1', 'r3', BedType.upper),
        bed('r3-u2', 'r3', BedType.upper),
        bed('r4-l1', 'r4', BedType.lower), // room unavailable
      ],
      tenants: [tenant],
      bookings: [
        BookingModel.fromJson({
          'booking_id': 'bk',
          'tenant_name': 'Future',
          'room_id': 'r3',
          'bed_id': 'r3-u2',
          'status': 'reserved',
          'move_in_date': '2026-12-20',
          'payment_date': '2026-12-01',
        }),
      ],
    ));
  }
  @override
  void add(ManagementEvent event) => events.add(event);
}

void main() {
  testWidgets('picks a free bed from grouped rooms and transfers',
      (tester) async {
    tester.view.physicalSize = const Size(360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final bloc = _Management();
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
      value: bloc,
      child: MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () => showTenantTransfer(context, tenant),
                child: const Text('open')),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Only usable beds: not the tenant's own, booked, or in a closed room.
    expect(find.byKey(const ValueKey('transfer-bed-r1-u1')), findsOneWidget);
    expect(find.byKey(const ValueKey('transfer-bed-r3-u2')), findsNothing);
    expect(find.byKey(const ValueKey('transfer-bed-r4-l1')), findsNothing);
    expect(find.text('Current room'), findsOneWidget);
    expect(find.text('All buildings'), findsOneWidget);
    expect(find.text('Pick a bed below'), findsOneWidget);

    // Nothing chosen yet: the button cannot transfer.
    final button = find.widgetWithText(FilledButton, 'Choose a bed');
    expect(tester.widget<FilledButton>(button).onPressed, isNull);

    // Filter to one building.
    await tester.ensureVisible(find.text('Deira'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deira'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('transfer-bed-r1-u1')), findsNothing);

    // An upper bed lists lower rent than the tenant pays: say so.
    await tester.tap(find.byKey(const ValueKey('transfer-bed-r3-u1')));
    await tester.pumpAndSettle();
    expect(find.textContaining('keeps paying'), findsOneWidget);
    expect(find.text('Moving to'), findsOneWidget);
    await tester.tap(find.text('Move to Room 201 · Upper bed 1'));
    await tester.pumpAndSettle();

    final update = bloc.events.single as UpdateTenant;
    expect(update.tenant.bedId, 'r3-u1');
    expect(update.tenant.roomId, 'r3');
    expect(update.tenant.buildingId, 'b2');
    expect(tester.takeException(), isNull);
  });
}
