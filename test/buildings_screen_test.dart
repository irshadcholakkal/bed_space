import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/buildings_management_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  final events = <ManagementEvent>[];
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
  @override
  void add(ManagementEvent event) => events.add(event);
}

RoomModel _room(String id, String building) => RoomModel(
    roomId: id,
    buildingId: building,
    roomNumber: id,
    totalCapacity: 2,
    lowerBedsCount: 1,
    upperBedsCount: 1,
    lowerBedRent: 700,
    upperBedRent: 600,
    utilityCostMonthly: 0);

BedModel _bed(String id, String room) => BedModel(
    bedId: id, roomId: room, bedType: BedType.lower, status: BedStatus.vacant);

final _data = ManagementLoaded(
  buildings: [
    BuildingModel(
        buildingId: 'a',
        buildingName: 'Al Nahda Residence',
        address: 'Sharjah',
        totalRooms: 2),
    BuildingModel(
        buildingId: 'b', buildingName: 'Marina', address: '', totalRooms: 0),
  ],
  rooms: [_room('101', 'a'), _room('102', 'a')],
  beds: [
    _bed('x1', '101'),
    _bed('x2', '101'),
    _bed('x3', '102'),
    _bed('x4', '102'),
  ],
  tenants: [
    TenantModel.fromJson({'tenant_id': 't1', 'bed_id': 'x1', 'active': 'TRUE'}),
    TenantModel.fromJson({'tenant_id': 't2', 'bed_id': 'x3', 'active': 'TRUE'}),
    TenantModel.fromJson({'tenant_id': 't3', 'bed_id': 'x4', 'active': 'TRUE'}),
  ],
);

Future<_Bloc> _pump(WidgetTester tester,
    {Size size = const Size(400, 800), double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final bloc = _Bloc(_data);
  addTearDown(bloc.close);
  await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
      value: bloc,
      child: MaterialApp(
          home: MediaQuery(
              data: MediaQueryData(
                  size: size, textScaler: TextScaler.linear(textScale)),
              child: const BuildingsManagementScreen()))));
  await tester.pump();
  return bloc;
}

void main() {
  testWidgets('lists buildings with occupancy and a summary', (tester) async {
    await _pump(tester);
    expect(find.text('2 buildings · 3 of 4 beds occupied'), findsOneWidget);
    expect(find.text('2 rooms · 3/4 occupied · 1 free'), findsOneWidget);
    expect(find.text('Sharjah'), findsOneWidget);
    expect(find.text('No rooms yet'), findsOneWidget);
  });

  testWidgets('a building with rooms cannot be deleted', (tester) async {
    final bloc = await _pump(tester);
    await tester.tap(find.byTooltip('Edit Al Nahda Residence'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete building'));
    await tester.tap(find.text('Delete building'));
    await tester.pumpAndSettle();
    expect(find.text("Can't delete Al Nahda Residence"), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Delete'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    // An empty building can be.
    await tester.tap(find.byTooltip('Edit Marina'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Delete building'));
    await tester.tap(find.text('Delete building'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(bloc.events.whereType<DeleteBuilding>().single.buildingId, 'b');
  });

  testWidgets('fits a small phone with large text', (tester) async {
    await _pump(tester, size: const Size(320, 640), textScale: 1.5);
    expect(tester.takeException(), isNull);
  });
}
