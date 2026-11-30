import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/tenants_management_screen.dart';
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
    TenantModel.fromJson({
      ..._tenant('gone', 'Old Tenant', '0', dueDay: 1).toJson(),
      'active': 'FALSE',
    }),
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
                  status: BedStatus.occupied),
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
    testWidgets('lists active tenants, most urgent first, at $size',
        (tester) async {
      await pump(tester, size);
      expect(tester.takeException(), isNull);
      expect(find.text('Old Tenant'), findsNothing);
      // 3 living here now; 4 on record including the one who checked out.
      final counts = find.byKey(const ValueKey('tenant-counts'));
      expect(find.descendant(of: counts, matching: find.text('3')),
          findsOneWidget);
      expect(find.descendant(of: counts, matching: find.text('Active')),
          findsOneWidget);
      expect(find.text('4 total'), findsOneWidget);
      expect(find.text('Paid this month'), findsOneWidget);
      expect(find.textContaining('Leaves'), findsOneWidget);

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
}
