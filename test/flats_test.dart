import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/rooms_screen.dart';
import 'package:bed_space/presentation/widgets/add_room_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'subrooms_test.dart' show RoomRepository, building, room;

RoomModel flat(String id, String name) => RoomModel(
    roomId: id,
    roomType: RoomType.flat,
    buildingId: 'building',
    roomNumber: name,
    totalCapacity: 0,
    lowerBedsCount: 0,
    upperBedsCount: 0,
    lowerBedRent: 0,
    upperBedRent: 0,
    utilityCostMonthly: 0);

RoomModel partition(String id, String name, String parent) => RoomModel(
    roomId: id,
    roomType: RoomType.partition,
    buildingId: 'building',
    roomNumber: name,
    parentRoomId: parent,
    totalCapacity: 1,
    lowerBedsCount: 1,
    upperBedsCount: 0,
    lowerBedRent: 900,
    upperBedRent: 0,
    utilityCostMonthly: 0);

class _Bloc extends ManagementBloc {
  _Bloc(RoomRepository repository, {List<BedModel> beds = const []})
      : super(repository: repository) {
    emit(ManagementLoaded(
        rooms: repository.rooms, buildings: [building], beds: beds));
  }
}

void main() {
  group('a flat holds rooms, partitions, studios and bedspaces', () {
    final flat101 = flat('f', '101');
    final inside = room('r', '1', parent: 'f');
    final part = partition('p', 'A', 'f');
    final rooms = [flat101, inside, part];

    test('names read Building > Flat > space', () {
      expect(flat101.displayName(rooms), 'Flat 101');
      expect(inside.displayName(rooms), 'Flat 101 / Room 1');
      expect(part.displayName(rooms), 'Flat 101 / Partition A');
      // Rooms that hold subrooms keep their old names.
      final main = room('m', '201');
      final sub = room('s', 'B', parent: 'm');
      expect(sub.displayName([main, sub]), 'Room 201 / Subroom B');
    });

    test('a flat is a container, not a rental space', () {
      expect(flat101.isFlat, isTrue);
      expect(flat101.isWholeUnit, isFalse);
      flat101.validateHierarchy(rooms);
      inside.validateHierarchy(rooms);
      part.validateHierarchy(rooms);

      final withBeds = RoomModel.fromJson(
          {...flat101.toJson(), 'total_capacity': 1, 'lower_beds_count': 1});
      expect(() => withBeds.validateHierarchy(rooms), throwsArgumentError);
      final nested = RoomModel.fromJson(
          {...flat('n', '102').toJson(), 'parent_room_id': 'f'});
      expect(() => nested.validateHierarchy(rooms), throwsArgumentError);
    });

    test('the type survives storage', () {
      expect(RoomModel.fromJson(flat101.toJson()).roomType, RoomType.flat);
    });
  });

  testWidgets('adding a flat saves it with no beds or rent', (tester) async {
    tester.view.physicalSize = const Size(400, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = RoomRepository([room('existing', '1')]);
    final bloc = _Bloc(repository);
    await tester.pumpWidget(MaterialApp(
        home: BlocProvider<ManagementBloc>.value(
            value: bloc,
            child: Builder(
                builder: (context) => Scaffold(
                    body: TextButton(
                        onPressed: () => showAddRoomDialog(context,
                            initialType: RoomType.flat),
                        child: const Text('Open')))))));
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Test Building').last);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Inside flat or room (optional)'), findsNothing);
    expect(find.text('Lower Beds'), findsNothing);
    expect(find.text('Lower Rent'), findsNothing);
    await tester.enterText(
        find.widgetWithText(TextField, 'Flat Number / Name'), '101');
    await tester.ensureVisible(find.widgetWithText(ElevatedButton, 'Add Flat'));
    await tester.tap(find.widgetWithText(ElevatedButton, 'Add Flat'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final added = repository.addedRoom!;
    expect(added.roomType, RoomType.flat);
    expect(added.roomNumber, '101');
    expect(added.parentRoomId, isNull);
    expect(added.totalCapacity, 0);
    expect(added.lowerBedRent, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => bloc.close());
  });

  testWidgets('a flat card counts the beds inside it once', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final repository = RoomRepository([
      flat('f', '101'),
      room('r', '1', parent: 'f'),
      partition('p', 'A', 'f')
    ]);
    final bloc = _Bloc(repository, beds: [
      BedModel(
          bedId: 'b1',
          roomId: 'r',
          bedType: BedType.lower,
          status: BedStatus.vacant),
      BedModel(
          bedId: 'b2',
          roomId: 'r',
          bedType: BedType.upper,
          status: BedStatus.occupied),
      BedModel(
          bedId: 'b3',
          roomId: 'p',
          bedType: BedType.lower,
          status: BedStatus.vacant),
    ]);
    await tester.pumpWidget(MaterialApp(
        home: BlocProvider<ManagementBloc>.value(
            value: bloc, child: const RoomsScreen())));
    await tester.pump();
    expect(find.text('Flat 101'), findsOneWidget);
    expect(find.text('2 / 3 beds and units available'), findsOneWidget);
    expect(find.text('2 spaces inside'), findsOneWidget);
    // Summary tile: two free beds, not four.
    expect(find.text('2'), findsWidgets);
    expect(find.text('4'), findsNothing);

    await tester.tap(find.text('Flat 101'));
    await tester.pump();
    expect(find.text('Flat 101 / Room 1'), findsOneWidget);
    expect(find.text('Flat 101 / Partition A'), findsOneWidget);

    await tester.tap(find.byTooltip('Room options').first);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Add room to flat'), findsOneWidget);
    expect(find.text('Edit flat'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() => bloc.close());
  });
}
