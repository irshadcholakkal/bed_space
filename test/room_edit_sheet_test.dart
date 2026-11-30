import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/presentation/widgets/add_building_form.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/widgets/room_edit_sheet.dart';

final room = RoomModel(
    roomId: 'room',
    buildingId: 'building',
    roomNumber: '101',
    totalCapacity: 2,
    lowerBedsCount: 1,
    upperBedsCount: 1,
    lowerBedRent: 700,
    upperBedRent: 600,
    utilityCostMonthly: 40,
    monthlyRent: 1500);

class _Repository extends Fake implements ManagementRepository {
  RoomModel? saved;
  bool fail = false;
  @override
  Future<void> updateRoom(RoomModel value) async {
    if (fail) throw StateError('Cannot reduce capacity: spaces are occupied.');
    saved = value;
  }
}

class _Bloc extends ManagementBloc {
  _Bloc(_Repository repository) : super(repository: repository) {
    emit(ManagementLoaded(rooms: [room]));
  }
}

void main() {
  for (final size in [const Size(360, 800), const Size(1200, 1000)]) {
    testWidgets(
        'edit room to a single studio and handle rejected capacity at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final repository = _Repository()..fail = true;
      final bloc = _Bloc(repository);
      addTearDown(bloc.close);
      await tester.pumpWidget(MultiRepositoryProvider(
          providers: [
            RepositoryProvider<ManagementRepository>.value(value: repository),
          ],
          child: BlocProvider<ManagementBloc>.value(
              value: bloc,
              child: MaterialApp(
                  home: Builder(
                      builder: (context) => Scaffold(
                          body: TextButton(
                              onPressed: () => showRoomEditSheet(context, room),
                              child: const Text('Edit'))))))));
      await tester.tap(find.text('Edit'));
      await tester.pumpAndSettle();
      // Current values, cleanly formatted.
      expect(find.text('No changes yet.'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(
                  find.widgetWithText(TextField, 'Lower bed rent'))
              .controller!
              .text,
          '700');
      await tester.tap(find.byKey(const ValueKey('choice-RoomType.studio')));
      await tester.pump();
      expect(find.text('Lower beds'), findsNothing);
      expect(find.widgetWithText(TextField, 'Upper bed rent'), findsNothing);
      await tester
          .ensureVisible(find.widgetWithText(TextField, 'Monthly unit rent'));
      await tester.enterText(
          find.widgetWithText(TextField, 'Monthly unit rent'), '2200');
      await tester.pump();
      expect(find.textContaining('Changes: studio'), findsOneWidget);
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(find.textContaining('spaces are occupied'), findsOneWidget);
      expect(repository.saved, isNull);
      repository.fail = false;
      await tester.ensureVisible(find.text('Save changes'));
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(repository.saved!.roomType, RoomType.studio);
      expect(repository.saved!.totalCapacity, 1);
      expect(repository.saved!.lowerBedsCount, 1);
      expect(repository.saved!.upperBedsCount, 0);
      expect(repository.saved!.lowerBedRent, 2200);
      expect(repository.saved!.monthlyRent, 1500);
      expect(find.text('Edit 101'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('beds in use cannot be removed', (tester) async {
    final repository = _Repository();
    final bloc = ManagementBloc(repository: repository);
    addTearDown(bloc.close);
    bloc.emit(ManagementLoaded(rooms: [
      room
    ], beds: [
      BedModel(
          bedId: 'l1',
          roomId: 'room',
          bedType: BedType.lower,
          status: BedStatus.occupied),
      BedModel(
          bedId: 'u1',
          roomId: 'room',
          bedType: BedType.upper,
          status: BedStatus.vacant),
    ], tenants: [
      TenantModel.fromJson({'tenant_id': 't', 'bed_id': 'l1', 'active': 'TRUE'})
    ]));
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
        value: bloc,
        child: MaterialApp(
            home: Scaffold(
                body: RoomEditForm(room: room, repository: repository)))));
    await tester.pump();
    expect(find.textContaining('1 bed is occupied or booked'), findsOneWidget);
    // Lower: 1 in use, so fewer is off. Upper: free, so it can go.
    expect(
        tester
            .widget<IconButton>(find.ancestor(
                of: find.byTooltip('fewer lower beds'),
                matching: find.byType(IconButton)))
            .onPressed,
        isNull);
    await tester.ensureVisible(find.byTooltip('fewer upper beds'));
    await tester.tap(find.byTooltip('fewer upper beds'));
    await tester.pump();
    expect(find.textContaining('Changes: 1 bed'), findsOneWidget);
  });

  testWidgets('edit building shows its size and rejects duplicate names',
      (tester) async {
    final repository = _Repository();
    final bloc = ManagementBloc(repository: repository);
    addTearDown(bloc.close);
    final marina = BuildingModel(
        buildingId: 'building',
        buildingName: 'Marina',
        address: 'Dubai',
        totalRooms: 1);
    final events = <String>[];
    bloc.emit(ManagementLoaded(buildings: [
      marina,
      BuildingModel(
          buildingId: 'other',
          buildingName: 'Al Nahda',
          address: '',
          totalRooms: 0),
    ], rooms: [
      room
    ], beds: [
      BedModel(
          roomId: 'room', bedType: BedType.lower, status: BedStatus.vacant),
    ]));
    await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
        value: bloc,
        child: MaterialApp(
            home: Scaffold(
                body: EditBuildingForm(
                    building: marina, onDelete: () => events.add('delete'))))));
    await tester.pump();
    expect(find.text('1 room · 1 bed · 0 tenants'), findsOneWidget);
    expect(find.text('No changes yet.'), findsOneWidget);
    await tester.enterText(
        find.widgetWithText(TextField, 'Building Name'), 'al nahda');
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
    await tester.pump();
    expect(find.textContaining('already have a building'), findsOneWidget);
    expect(find.text('Delete building'), findsOneWidget);
  });

  testWidgets('room and building editors fit a small phone with large text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final repository = _Repository();
    final bloc = _Bloc(repository);
    addTearDown(bloc.close);
    for (final form in <Widget>[
      RoomEditForm(room: room, repository: repository, onDelete: () {}),
      EditBuildingForm(
          building: BuildingModel(
              buildingId: 'building',
              buildingName: 'Marina Residence Tower',
              address: '',
              totalRooms: 1),
          onDelete: () {}),
    ]) {
      await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
          value: bloc,
          child: MaterialApp(
              home: MediaQuery(
                  data: const MediaQueryData(
                      size: Size(320, 640), textScaler: TextScaler.linear(1.5)),
                  child: Scaffold(body: form)))));
      await tester.pump();
      expect(tester.takeException(), isNull);
    }
  });
}
