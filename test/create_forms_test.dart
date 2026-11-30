import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/widgets/add_building_form.dart';
import 'package:bed_space/presentation/widgets/add_room_dialog.dart';
import 'package:bed_space/presentation/widgets/add_tenant_form.dart';
import 'package:bed_space/presentation/widgets/edit_tenant_form.dart';
import 'package:bed_space/presentation/widgets/form_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

import 'subrooms_test.dart' show RoomRepository, SeededManagementBloc, room;

class _Repository extends Fake implements ManagementRepository {}

/// Records events instead of running them.
class _Bloc extends ManagementBloc {
  final events = <ManagementEvent>[];
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
  @override
  void add(ManagementEvent event) => events.add(event);
}

final _building = BuildingModel(
    buildingId: 'b1', buildingName: 'Marina', address: 'Dubai', totalRooms: 1);
final _room = RoomModel(
    roomId: 'r1',
    buildingId: 'b1',
    roomNumber: '101',
    totalCapacity: 3,
    lowerBedsCount: 2,
    upperBedsCount: 1,
    lowerBedRent: 700,
    upperBedRent: 600,
    utilityCostMonthly: 0);
BedModel _bed(String id, BedType type, [BedStatus status = BedStatus.vacant]) =>
    BedModel(bedId: id, roomId: 'r1', bedType: type, status: status);

Future<void> pumpForm(WidgetTester tester, ManagementBloc bloc, Widget form,
    {Size size = const Size(400, 900), double textScale = 1}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
      value: bloc,
      child: MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!),
          home: Scaffold(body: form))));
  await tester.pump();
}

void main() {
  group('add building', () {
    testWidgets('needs a name and refuses a duplicate', (tester) async {
      final bloc = _Bloc(ManagementLoaded(buildings: [_building]));
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, const AddBuildingForm());
      await tester.tap(find.widgetWithText(FilledButton, 'Add building'));
      await tester.pump();
      expect(find.text('Enter the building name.'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Building Name'), ' marina ');
      await tester.tap(find.widgetWithText(FilledButton, 'Add building'));
      await tester.pump();
      expect(find.textContaining('already have a building'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Building Name'), 'Al Nahda');
      await tester.enterText(
          find.widgetWithText(TextField, 'Address'), 'Sharjah');
      await tester.tap(find.widgetWithText(FilledButton, 'Add building'));
      await tester.pump();
      final added = bloc.events.whereType<AddBuilding>().single.building;
      expect(added.buildingName, 'Al Nahda');
      expect(added.address, 'Sharjah');
    });
  });

  group('add room', () {
    testWidgets('bed steppers set capacity and the summary', (tester) async {
      final repository = RoomRepository([room('existing', '1')]);
      final bloc = SeededManagementBloc(repository);
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, const AddRoomForm());
      // One building: chosen automatically.
      expect(find.text('Test Building'), findsOneWidget);
      expect(find.text('2 beds · up to AED 1,250 a month when full'),
          findsOneWidget);
      await tester.ensureVisible(find.byTooltip('fewer upper beds'));
      await tester.pump();
      await tester.tap(find.byTooltip('more lower beds'));
      await tester.pump();
      await tester.tap(find.byTooltip('more lower beds'));
      await tester.pump();
      await tester.tap(find.byTooltip('fewer upper beds'));
      await tester.pump();
      expect(find.text('3 beds · up to AED 1,950 a month when full'),
          findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Add Room'));
      await tester.pump();
      expect(find.text('Enter a name or number.'), findsOneWidget);

      await tester.enterText(
          find.widgetWithText(TextField, 'Room Number / Name'), '7');
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Add Room'));
      await tester.tap(find.widgetWithText(FilledButton, 'Add Room'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final added = repository.addedRoom!;
      expect(added.roomNumber, '7');
      expect(added.lowerBedsCount, 3);
      expect(added.upperBedsCount, 0);
      expect(added.totalCapacity, 3);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => bloc.close());
    });

    testWidgets('a unit needs its rent', (tester) async {
      final repository = RoomRepository([room('existing', '1')]);
      final bloc = SeededManagementBloc(repository);
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, const AddRoomForm());
      await tester.tap(find.byKey(const ValueKey('choice-RoomType.partition')));
      await tester.pump();
      expect(find.text('Lower beds'), findsNothing);
      await tester.enterText(
          find.widgetWithText(TextField, 'Room Number / Name'), 'P1');
      await tester.tap(find.widgetWithText(FilledButton, 'Add Room'));
      await tester.pump();
      expect(find.text('Enter the monthly rent.'), findsOneWidget);
      expect(repository.addedRoom, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() => bloc.close());
    });

    for (final (size, scale) in const [
      (Size(320, 640), 1.0),
      (Size(320, 640), 1.5),
      (Size(1200, 900), 1.0),
    ]) {
      testWidgets('fits $size at $scale x text', (tester) async {
        final repository = RoomRepository([room('existing', '1')]);
        final bloc = SeededManagementBloc(repository);
        addTearDown(bloc.close);
        await pumpForm(tester, bloc, const AddRoomForm(),
            size: size, textScale: scale);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(() => bloc.close());
      });
    }
  });

  group('add tenant', () {
    ManagementLoaded data() => ManagementLoaded(
          buildings: [_building],
          rooms: [_room],
          beds: [
            _bed('l1', BedType.lower),
            _bed('l2', BedType.lower),
            _bed('u1', BedType.upper),
          ],
          tenants: [
            TenantModel.fromJson(
                {'tenant_id': 't', 'bed_id': 'l1', 'active': 'TRUE'})
          ],
        );

    testWidgets('lists each free bed with its price and fills the rent',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, const AddTenantForm());
      // Free beds are listed straight away, grouped by room.
      expect(find.text('2 free'), findsOneWidget);
      // l1 has an active tenant, so it is not offered.
      expect(find.byKey(const ValueKey('bed-l1')), findsNothing);
      expect(find.text('Lower bed 2 · AED 700'), findsOneWidget);
      await tester.tap(find.text('Upper bed 1 · AED 600'));
      await tester.pump();
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Monthly rent'))
              .controller!
              .text,
          '600');
      expect(find.textContaining('Upper bed 1, Room 101'), findsOneWidget);
      // The picked bed collapses into a card that can be changed.
      expect(find.text('Upper bed 1 · AED 600'), findsOneWidget);
      await tester.tap(find.text('Change'));
      await tester.pump();
      expect(find.text('Lower bed 2 · AED 700'), findsOneWidget);
    });

    testWidgets('can record the first rent with the new tenant',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(
          tester,
          bloc,
          const AddTenantForm(
              buildingId: 'b1', roomId: 'r1', bedId: 'u1', rent: 600));
      await tester.enterText(
          find.widgetWithText(TextField, 'Full name'), 'Ravi Kumar');
      final toggle = find.byType(Switch);
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
      final received = find.byWidgetPredicate((widget) =>
          widget is TextField &&
          (widget.decoration?.labelText ?? '').endsWith('rent received'));
      expect(received, findsOneWidget);
      // Prefilled with what is owed for the move-in month.
      expect(tester.widget<TextField>(received).controller!.text, isNotEmpty);
      await tester.enterText(received, '450');
      await tester.tap(find.widgetWithText(FilledButton, 'Add tenant'));
      await tester.pump();
      final event = bloc.events.whereType<AddTenant>().single;
      expect(event.firstRent, 450);
      expect(event.tenant.rentAmount, 600);
    });

    testWidgets('reuses a saved customer for a new stay', (tester) async {
      final pastStay = TenantModel(
        tenantId: 'past-stay',
        customerId: 'returning-customer',
        tenantName: 'Ravi Kumar',
        phone: '+971 50 123 4567',
        buildingId: 'b1',
        roomId: 'r1',
        bedId: 'l2',
        rentAmount: 450,
        advanceAmount: 500,
        joiningDate: DateTime(2020, 2, 10),
        checkoutDate: DateTime(2020, 4, 10),
        rentDueDay: 10,
        active: false,
        monthlyDiscount: 50,
        monthlyExtras: [
          MonthlyExtra(
              id: 'parking',
              label: 'Parking',
              amount: 25,
              fromMonth: '2020-02'),
        ],
      );
      final seeded = data();
      final bloc = _Bloc(seeded.copyWith(tenants: [
        ...seeded.tenants,
        pastStay,
        pastStay.copyWith(
            tenantId: 'another-stay',
            tenantName: 'Another Customer',
            phone: '+971 55 765 4321'),
      ]));
      addTearDown(bloc.close);
      await pumpForm(
          tester,
          bloc,
          const AddTenantForm(
              buildingId: 'b1', roomId: 'r1', bedId: 'u1', rent: 600));

      await tester.tap(find.text('Use saved customer'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).hitTestable(), '50-123');
      await tester.pump();
      expect(find.text('Another Customer'), findsNothing);
      await tester.tap(find.text('Ravi Kumar'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(FilledButton, 'Add tenant'));
      await tester.pump();
      final event = bloc.events.whereType<AddTenant>().single;
      final stay = event.tenant;
      expect(stay.tenantId, isNot(pastStay.tenantId));
      expect(stay.customerId, pastStay.customerId);
      expect(stay.tenantName, pastStay.tenantName);
      expect(stay.phone, pastStay.phone);
      expect(stay.active, isTrue);
      expect(stay.bedId, 'u1');
      expect(stay.checkoutDate, isNull);
      expect(stay.joiningDate, DateUtils.dateOnly(DateTime.now()));
      expect(stay.rentAmount, 600);
      expect(stay.advanceAmount, 0);
      expect(stay.monthlyDiscount, 0);
      expect(stay.monthlyExtras, isEmpty);
      expect(event.firstRent, 0);
    });

    testWidgets('rejects a phone number that is too short', (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(
          tester,
          bloc,
          const AddTenantForm(
              buildingId: 'b1', roomId: 'r1', bedId: 'u1', rent: 600));
      await tester.enterText(
          find.widgetWithText(TextField, 'Full name'), 'Ravi Kumar');
      await tester.enterText(
          find.widgetWithText(TextField, 'Phone (WhatsApp)'), '0501');
      await tester.tap(find.widgetWithText(FilledButton, 'Add tenant'));
      await tester.pump();
      expect(find.textContaining('Check the phone number'), findsOneWidget);
      expect(bloc.events.whereType<AddTenant>(), isEmpty);
    });

    testWidgets('asks for a name, then saves the chosen bed', (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(
          tester,
          bloc,
          const AddTenantForm(
              buildingId: 'b1', roomId: 'r1', bedId: 'u1', rent: 600));
      await tester.tap(find.widgetWithText(FilledButton, 'Add tenant'));
      await tester.pump();
      expect(find.text("Enter the tenant's name."), findsOneWidget);
      expect(bloc.events.whereType<AddTenant>(), isEmpty);

      await tester.enterText(
          find.widgetWithText(TextField, 'Full name'), 'Ravi Kumar');
      await tester.tap(find.widgetWithText(FilledButton, 'Add tenant'));
      await tester.pump();
      final tenant = bloc.events.whereType<AddTenant>().single.tenant;
      expect(tenant.tenantName, 'Ravi Kumar');
      expect(tenant.bedId, 'u1');
      expect(tenant.rentAmount, 600);
      expect(tenant.advanceAmount, 0);
      expect(bloc.events.whereType<AddTenant>().single.firstRent, 0);
    });

    testWidgets('fits a small phone with large text', (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(
          tester,
          bloc,
          const AddTenantForm(
              buildingId: 'b1', roomId: 'r1', bedId: 'u1', rent: 600),
          size: const Size(320, 640),
          textScale: 1.5);
      expect(tester.takeException(), isNull);
    });

    testWidgets('bed picker fits a small phone with large text',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, const AddTenantForm(),
          size: const Size(320, 640), textScale: 1.5);
      expect(find.text('2 free'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('money helpers', () {
    expect(formatMoney(1250), 'AED 1,250');
    expect(formatMoney(52.5), 'AED 52.50');
    expect(parseMoney(''), isNull);
    expect(parseMoney('-1'), isNull);
    expect(parseMoney('600'), 600);
  });

  group('edit tenant', () {
    final ravi = TenantModel(
        tenantId: 't1',
        tenantName: 'Ravi Kumar',
        phone: '+971501112222',
        buildingId: 'b1',
        roomId: 'r1',
        bedId: 'u1',
        rentAmount: 600,
        advanceAmount: 500,
        joiningDate: DateTime(2026, 3, 4),
        rentDueDay: 4,
        active: true);
    ManagementLoaded data() => ManagementLoaded(
          buildings: [_building],
          rooms: [_room],
          beds: [
            _bed('l1', BedType.lower),
            _bed('l2', BedType.lower),
            _bed('u1', BedType.upper, BedStatus.occupied),
          ],
          tenants: [
            ravi,
            TenantModel.fromJson(
                {'tenant_id': 'x', 'bed_id': 'l1', 'active': 'TRUE'}),
          ],
        );

    testWidgets('shows current values cleanly and saves only when changed',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, EditTenantForm(tenant: ravi));
      // Whole amounts, not 600.0.
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Monthly rent'))
              .controller!
              .text,
          '600');
      expect(find.text('Upper bed 1 · AED 600'), findsOneWidget);
      expect(find.text('No changes yet.'), findsOneWidget);
      expect(
          tester
              .widget<FilledButton>(
                  find.widgetWithText(FilledButton, 'Save changes'))
              .onPressed,
          isNull);

      await tester.enterText(
          find.widgetWithText(TextField, 'Monthly rent'), '650');
      await tester.pump();
      expect(find.textContaining('rent AED 600 → AED 650'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
      await tester.pump();
      final saved = bloc.events.whereType<UpdateTenant>().single.tenant;
      expect(saved.rentAmount, 650);
      expect(saved.bedId, 'u1');
      expect(saved.advanceAmount, 500);
      expect(saved.rentDueDay, 4);
    });

    testWidgets('moving keeps the rent unless the owner picks the bed price',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, EditTenantForm(tenant: ravi));
      await tester.tap(find.text('Move'));
      await tester.pump();
      // l1 belongs to another tenant; u1 is Ravi's own.
      expect(find.byKey(const ValueKey('bed-l1')), findsNothing);
      expect(find.byKey(const ValueKey('bed-u1')), findsNothing);
      await tester.tap(find.byKey(const ValueKey('bed-l2')));
      await tester.pump();
      expect(find.textContaining('Moving from Upper bed 1'), findsOneWidget);
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, 'Monthly rent'))
              .controller!
              .text,
          '600');
      await tester.ensureVisible(find.text('Use new bed price AED 700'));
      await tester.tap(find.text('Use new bed price AED 700'));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
      await tester.pump();
      final saved = bloc.events.whereType<UpdateTenant>().single.tenant;
      expect([saved.bedId, saved.rentAmount], ['l2', 700]);
    });

    testWidgets('keep current bed undoes a move', (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, EditTenantForm(tenant: ravi));
      await tester.tap(find.text('Move'));
      await tester.pump();
      await tester.tap(find.text('Keep current bed'));
      await tester.pump();
      expect(find.text('Upper bed 1 · AED 600'), findsOneWidget);
      expect(find.text('No changes yet.'), findsOneWidget);
    });

    testWidgets('asks for a name and a valid phone', (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, EditTenantForm(tenant: ravi));
      await tester.enterText(find.widgetWithText(TextField, 'Full name'), ' ');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
      await tester.pump();
      expect(find.text("Enter the tenant's name."), findsOneWidget);
      await tester.enterText(
          find.widgetWithText(TextField, 'Full name'), 'Ravi K');
      await tester.enterText(
          find.widgetWithText(TextField, 'Phone (WhatsApp)'), '12');
      await tester.tap(find.widgetWithText(FilledButton, 'Save changes'));
      await tester.pump();
      expect(find.textContaining('Check the phone number'), findsOneWidget);
      expect(bloc.events.whereType<UpdateTenant>(), isEmpty);
    });

    testWidgets('fits a small phone with large text, also while moving',
        (tester) async {
      final bloc = _Bloc(data());
      addTearDown(bloc.close);
      await pumpForm(tester, bloc, EditTenantForm(tenant: ravi),
          size: const Size(320, 640), textScale: 1.5);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('Move'));
      await tester.tap(find.text('Move'));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
