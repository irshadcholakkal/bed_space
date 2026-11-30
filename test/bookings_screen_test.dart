import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/blocs/room/room_bloc.dart';
import 'package:bed_space/presentation/screens/bookings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'property_financials_test.dart' as fixtures;

class _Repository extends Fake implements ManagementRepository {
  BookingModel? saved;
  Map<String, dynamic>? data;
  @override
  Stream<Map<String, dynamic>> getAllDataStream() => Stream.value(data!);
  @override
  Future<void> addBooking(BookingModel booking) async => saved = booking;
}

class _Bloc extends ManagementBloc {
  _Bloc(ManagementRepository repository, ManagementLoaded data)
      : super(repository: repository) {
    emit(data);
  }
}

void main() {
  test(
      'room occupancy excludes reserved upper and lower beds from availability',
      () async {
    final today = BookingModel.day(DateTime.now());
    final repository = _Repository()
      ..data = {
        'buildings': fixtures.buildings,
        'rooms': fixtures.spaces,
        'tenants': <TenantModel>[],
        'beds': [
          for (final type in BedType.values)
            BedModel(
                bedId: type.name,
                roomId: 'parent',
                bedType: type,
                status: BedStatus.vacant),
        ],
        'bookings': [
          for (final type in BedType.values)
            BookingModel(
                bookingId: type.name,
                tenantName: 'Booked ${type.name}',
                phone: '050123',
                buildingId: 'b1',
                roomId: 'parent',
                bedId: type.name,
                moveInDate: today,
                rentAmount: 1000,
                advanceAmount: 0,
                rentPaid: 0,
                paymentDate: today,
                rentDueDay: 1),
        ],
      };
    final bloc = RoomBloc(repository: repository);
    bloc.add(const RoomLoadRequested());
    final loaded = await bloc.stream.firstWhere((state) => state is RoomsLoaded)
        as RoomsLoaded;
    final room = loaded.roomsByBuilding['b1']!
        .firstWhere((room) => room.room.roomId == 'parent');
    expect(room.vacantLowerBeds, 0);
    expect(room.vacantUpperBeds, 0);
    await bloc.close();
  });
  for (final size in [const Size(360, 800), const Size(1440, 1000)]) {
    for (final occupied in [false, true]) {
      testWidgets('Book a ${occupied ? 'departing' : 'vacant'} bed at $size',
          (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final repository = _Repository();
        final bloc = _Bloc(
            repository,
            ManagementLoaded(
                buildings: fixtures.buildings,
                rooms: fixtures.spaces,
                beds: [
                  BedModel(
                      bedId: 'bed',
                      roomId: 'parent',
                      bedType: BedType.lower,
                      status: occupied ? BedStatus.occupied : BedStatus.vacant)
                ],
                tenants: [
                  if (occupied)
                    TenantModel.fromJson({
                      ...fixtures.tenants.first.toJson(),
                      'bed_id': 'bed',
                      'checkout_date':
                          BookingModel.day(DateTime.now()).toIso8601String(),
                    })
                  else
                    fixtures.tenants.first.copyWith(
                      tenantName: 'Future Tenant',
                      phone: '0501234567',
                      bedId: 'bed',
                      active: false,
                    ),
                ]));
        addTearDown(bloc.close);
        await tester.pumpWidget(Provider<ManagementRepository>.value(
            value: repository,
            child: BlocProvider<ManagementBloc>.value(
                value: bloc,
                child: const MaterialApp(home: BookingsScreen()))));
        await tester.tap(find.text('Book a bed'));
        await tester.pumpAndSettle();
        Finder input(String label) => find.byWidgetPredicate((widget) =>
            widget is TextField && widget.decoration?.labelText == label);
        // Two buildings: choose one to see its beds.
        await tester.tap(find.byKey(const ValueKey('building-b1')));
        await tester.pumpAndSettle();
        // Beds that free up by the move-in day say so on the chip.
        final chip = find.byKey(const ValueKey('bed-bed'));
        await tester.ensureVisible(chip);
        expect(find.textContaining(RegExp(r'free \d')),
            occupied ? findsOneWidget : findsNothing);
        await tester.tap(chip);
        await tester.pumpAndSettle();
        if (occupied) {
          expect(find.textContaining('They stay checked in'), findsOneWidget);
        } else {
          final savedCustomer = find.text('Use saved customer');
          await tester.ensureVisible(savedCustomer);
          await tester.tap(savedCustomer);
          await tester.pumpAndSettle();
          expect(find.text('0501234567 · Inactive'), findsOneWidget);
          await tester.tap(find.text('Future Tenant'));
          await tester.pumpAndSettle();
        }
        final rentMonth = DateFormat('MMMM').format(DateTime.now());
        for (final pair in [
          if (occupied) ...[
            ('Full name', 'Future Tenant'),
            ('Phone (WhatsApp)', '0501234567'),
          ],
          ('Monthly rent', '1000'),
          ('Deposit (advance)', '200'),
          ('$rentMonth rent', '500'),
        ]) {
          await tester.ensureVisible(input(pair.$1));
          await tester.enterText(input(pair.$1), pair.$2);
          await tester.pump();
        }
        expect(find.text('Paid on'), findsOneWidget);
        await tester.tap(find.text('Reserve bed'));
        await tester.pumpAndSettle();
        expect(repository.saved?.tenantName, 'Future Tenant');
        expect(repository.saved?.phone, '0501234567');
        if (!occupied) {
          expect(
              repository.saved?.customerId, fixtures.tenants.first.customerKey);
        }
        expect(repository.saved?.advanceAmount, 200);
        expect(repository.saved?.rentPaid, 500);
        expect(repository.saved?.bedId, 'bed');
        expect(tester.takeException(), isNull);
      });
    }
  }
}
