import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/tenants_management_screen.dart';
import 'package:bed_space/presentation/widgets/add_tenant_form.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'property_financials_test.dart' as fixtures;

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  _Bloc(ManagementRepository repository, ManagementLoaded data)
      : super(repository: repository) {
    emit(data);
  }
}

TenantModel _tenant(String id, String name, String phone,
        {required int dueDay, DateTime? checkout}) =>
    TenantModel(
      tenantId: id,
      tenantName: name,
      phone: phone,
      buildingId: 'b1',
      roomId: 'parent',
      bedId: 'bed-$id',
      rentAmount: 1000,
      advanceAmount: 500,
      joiningDate: DateTime(2020),
      rentDueDay: dueDay,
      active: true,
      checkoutDate: checkout,
    );

void main() {
  final now = DateTime.now();
  final month = DateFormat('yyyy-MM').format(now);
  // Day 1 is past (or today) for the "late" tenant; the last day is ahead.
  final lastDay = DateTime(now.year, now.month + 1, 0).day;
  final tenants = [
    _tenant('paid', 'Zara Paid', '0501110000', dueDay: lastDay),
    _tenant('late', 'Amir Late', '0502220000', dueDay: 1),
    _tenant('leaving', 'Mona Leaving', '0503330000',
        dueDay: lastDay, checkout: DateTime(now.year + 1)),
    _tenant('gone', 'Old Tenant', '0504440000',
            dueDay: 1, checkout: DateTime(now.year - 1, 12, 31))
        .copyWith(active: false),
    _tenant('inactive', 'Inactive Tenant', '0505550000', dueDay: 1)
        .copyWith(active: false),
  ];

  Future<void> pump(WidgetTester tester, Size size) async {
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
            for (final t in tenants)
              BedModel(
                  bedId: t.bedId,
                  roomId: 'parent',
                  bedType: BedType.lower,
                  status: t.active ? BedStatus.occupied : BedStatus.vacant),
          ],
          tenants: tenants,
          payments: [
            PaymentModel(
                tenantId: 'paid',
                amount: 1000,
                paymentMonth: month,
                paidDate: now),
          ],
        ));
    addTearDown(bloc.close);
    await tester.pumpWidget(Provider<ManagementRepository>.value(
        value: repository,
        child: BlocProvider<ManagementBloc>.value(
            value: bloc,
            child: const MaterialApp(home: TenantsManagementScreen()))));
    await tester.pump();
  }

  for (final size in [const Size(360, 1400), const Size(1440, 1000)]) {
    testWidgets('lists all tenants with their stay statuses at $size',
        (tester) async {
      await pump(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('All (5)'), findsOneWidget);
      expect(find.text('Old Tenant'), findsOneWidget);
      expect(find.textContaining('Checked out · '), findsOneWidget);
      final counts = find.byKey(const ValueKey('tenant-counts'));
      expect(find.descendant(of: counts, matching: find.text('3')),
          findsOneWidget);
      expect(find.descendant(of: counts, matching: find.text('Active')),
          findsOneWidget);
      expect(find.text('5 total'), findsOneWidget);
      expect(find.text('Paid this month'), findsOneWidget);
      expect(find.textContaining('Checkout scheduled · '), findsOneWidget);

      final names = ['Amir Late', 'Mona Leaving', 'Zara Paid'];
      final tops = [for (final n in names) tester.getTopLeft(find.text(n)).dy];
      // On day 1 the "late" tenant is due today rather than overdue, which
      // still ranks first.
      expect(tops, orderedEquals([...tops]..sort()));
    });
  }

  Future<void> tapChip(WidgetTester tester, String label) async {
    final chip = find.textContaining('$label (');
    await tester.ensureVisible(chip);
    await tester.pump();
    await tester.tap(chip);
    await tester.pump();
  }

  testWidgets('filters, search and reset', (tester) async {
    await pump(tester, const Size(400, 1400));

    await tapChip(tester, 'Paid');
    await tester.pump();
    expect(find.text('Zara Paid'), findsOneWidget);
    expect(find.text('Amir Late'), findsNothing);

    await tapChip(tester, 'Checking out');
    await tester.pump();
    expect(find.text('Mona Leaving'), findsOneWidget);
    expect(find.text('Zara Paid'), findsNothing);

    await tapChip(tester, 'Inactive');
    expect(find.text('Inactive Tenant'), findsOneWidget);
    expect(find.text('Inactive'), findsOneWidget);
    expect(find.text('Old Tenant'), findsNothing);

    await tapChip(tester, 'All');
    await tester.enterText(find.byType(TextField), '050-222');
    await tester.pump();
    expect(find.text('Amir Late'), findsOneWidget);
    expect(find.text('Zara Paid'), findsNothing);

    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pump();
    expect(find.text('No matching tenants'), findsOneWidget);
    await tester.tap(find.text('Reset filters'));
    await tester.pump();
    expect(find.text('Zara Paid'), findsOneWidget);
  });

  testWidgets('finds a checked-out tenant and starts a return check-in',
      (tester) async {
    await pump(tester, const Size(400, 1200));

    await tester.enterText(find.byType(TextField), '050-444');
    await tester.pump();
    expect(find.text('Old Tenant'), findsOneWidget);
    expect(find.text('0504440000'), findsOneWidget);
    expect(find.text('Mona Leaving'), findsNothing);

    await tapChip(tester, 'Checked out');
    expect(find.text('Old Tenant'), findsOneWidget);
    expect(find.text('Mona Leaving'), findsNothing);

    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pump();
    expect(find.text('Old Tenant'), findsNothing);
    await tester.enterText(find.byType(TextField), '050-444');
    await tester.pump();
    expect(find.text('Old Tenant'), findsOneWidget);

    await tester.tap(find.text('Check in again'));
    await tester.pumpAndSettle();
    final form = find.byType(AddTenantForm);
    expect(form, findsOneWidget);
    expect(find.descendant(of: form, matching: find.text('Old Tenant')),
        findsOneWidget);
    expect(find.descendant(of: form, matching: find.text('0504440000')),
        findsOneWidget);
    expect(
        find.text('Choose a building to see its free beds.'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('building-b1')));
    await tester.pumpAndSettle();
    final oldBed = find.byKey(const ValueKey('bed-bed-gone'));
    expect(tester.widget<ChoiceChip>(oldBed).selected, isFalse);
  });
}
