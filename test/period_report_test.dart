import 'dart:typed_data';

import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/services/period_report.dart';
import 'package:bed_space/data/services/workspace_report_files.dart';
import 'package:bed_space/presentation/blocs/management/management_bloc.dart';
import 'package:bed_space/presentation/screens/reports_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';

class _Repository extends Fake implements ManagementRepository {}

class _Bloc extends ManagementBloc {
  _Bloc(ManagementLoaded data) : super(repository: _Repository()) {
    emit(data);
  }
}

final _now = DateTime(2026, 3, 20);
final _buildings = [
  BuildingModel(
      buildingId: 'b1', buildingName: 'Palm', address: '', totalRooms: 1),
];
final _rooms = [
  RoomModel(
      roomId: 'r1',
      buildingId: 'b1',
      roomNumber: '101',
      totalCapacity: 2,
      lowerBedsCount: 1,
      upperBedsCount: 1,
      lowerBedRent: 1000,
      upperBedRent: 800,
      utilityCostMonthly: 0),
];
TenantModel _tenant(String id, DateTime joined, {DateTime? checkout}) =>
    TenantModel(
        tenantId: id,
        tenantName: 'Tenant $id',
        phone: '050$id',
        buildingId: 'b1',
        roomId: 'r1',
        bedId: 'bed$id',
        rentAmount: 1000,
        advanceAmount: 0,
        joiningDate: joined,
        rentDueDay: 5,
        active: checkout == null,
        checkoutDate: checkout);

final _tenants = [
  _tenant('a', DateTime(2025, 6, 1)),
  // Arrives mid-February: half a month's rent (prorated) in February.
  _tenant('b', DateTime(2026, 2, 15), checkout: DateTime(2026, 3, 31)),
];
final _payments = [
  PaymentModel(
      tenantId: 'a',
      amount: 1000,
      paymentMonth: '2026-02',
      paidDate: DateTime(2026, 2, 4)),
  PaymentModel(
      tenantId: 'a',
      amount: 400,
      paymentMonth: '2026-03',
      paidDate: DateTime(2026, 3, 6)),
];
final _expenses = [
  ExpenseModel(
      roomId: 'r1',
      expenseType: ExpenseType.maintenance,
      amount: 150,
      date: DateTime(2026, 2, 10)),
  ExpenseModel(
      roomId: 'r1',
      expenseType: ExpenseType.refund,
      amount: 50,
      date: DateTime(2026, 3, 2)),
];

PeriodReport _build(ReportPeriod period) => PeriodReport.build(
    period: period,
    buildings: _buildings,
    rooms: _rooms,
    tenants: _tenants,
    payments: _payments,
    expenses: _expenses,
    now: _now);

void main() {
  test('periods cover whole months, quarters, years and custom dates', () {
    final feb = ReportPeriod.month(2026, 2);
    expect(feb.start, DateTime(2026, 2, 1));
    expect(feb.end, DateTime(2026, 2, 28));
    expect(feb.slug, '2026-02');
    expect(ReportPeriod.quarter(2026, 4).months,
        ['2026-10', '2026-11', '2026-12']);
    expect(ReportPeriod.year(2026).slug, '2026');
    final custom =
        ReportPeriod.range(DateTime(2026, 3, 10), DateTime(2026, 2, 20));
    expect(custom.start, DateTime(2026, 2, 20), reason: 'reversed ends swap');
    expect(custom.wholeMonths, isFalse);
    expect(custom.months, ['2026-02', '2026-03']);
  });

  test('a month report adds up rent, expenses and net', () {
    final report = _build(ReportPeriod.month(2026, 2));
    final t = report.totals;
    // Proration follows BillingSnapshot: 14 days on a 30-day month.
    expect(t.rentDue, closeTo(1000 + 1000 * 14 / 30, 0.01));
    expect(t.collected, 1000);
    expect(t.expenses, 150);
    expect(t.refunds, 0);
    expect(t.net, 850);
    expect(t.moveIns, 1);
    expect(t.tenants, 2);
    expect(report.tables[ReportSection.monthly]!.rows, hasLength(1));
    expect(report.tables[ReportSection.payments]!.rows, hasLength(1));
  });

  test('a quarter sums its months and lists movements in date order', () {
    final report = _build(ReportPeriod.quarter(2026, 1));
    final t = report.totals;
    expect(t.collected, 1400);
    expect(t.expenses, 150);
    expect(t.refunds, 50);
    expect(t.net, 1200);
    expect(t.checkOuts, 1);
    final monthly = report.tables[ReportSection.monthly]!.rows;
    expect(monthly.map((r) => r.first), ['Jan 2026', 'Feb 2026', 'Mar 2026']);
    final events = report.tables[ReportSection.movements]!.rows;
    expect(events.map((r) => r[1]), ['Moved in', 'Leaving']);
    final property = report.tables[ReportSection.properties]!.rows.single;
    expect(property.first, 'Palm');
    expect(property[3], 1400);
  });

  test('custom dates count expenses and receipts only inside the dates', () {
    final report =
        _build(ReportPeriod.range(DateTime(2026, 2, 5), DateTime(2026, 3, 5)));
    expect(report.totals.received, 0, reason: 'payments were on 4 Feb, 6 Mar');
    expect(report.totals.expenses, 150);
    expect(report.totals.refunds, 50);
    expect(report.tables[ReportSection.summary]!.rows.last.first, 'Note');
  });

  test('every format produces a file', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final report = _build(ReportPeriod.quarter(2026, 1));
    for (final format in WorkspaceReportFormat.values) {
      final bytes = await WorkspaceReportFiles.generateTabular(
          report.tablesFor(ReportSection.values), format,
          title: report.title);
      expect(bytes, isNotEmpty, reason: format.label);
    }
  });

  for (final size in [const Size(360, 780), const Size(1280, 900)]) {
    testWidgets('pick a period and download at $size', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final saved = <String>[];
      final bloc = _Bloc(ManagementLoaded(
          buildings: _buildings,
          rooms: _rooms,
          tenants: _tenants,
          payments: _payments,
          expenses: _expenses));
      addTearDown(bloc.close);
      await tester.pumpWidget(BlocProvider<ManagementBloc>.value(
          value: bloc,
          child: MaterialApp(
              home: ReportsScreen(
                  now: _now,
                  save: (name, Uint8List bytes) async {
                    saved.add(name);
                    return bytes.isNotEmpty;
                  }))));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.text('March 2026'), findsOneWidget);

      await tester.tap(find.byTooltip('Previous'));
      await tester.pump();
      expect(find.text('February 2026'), findsOneWidget);

      await tester.tap(find.text('Year'));
      await tester.pump();
      expect(find.text('2026'), findsOneWidget);

      await tester.scrollUntilVisible(find.text('Excel'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.ensureVisible(find.text('Excel'));
      await tester.pump();
      await tester.tap(find.text('Excel'));
      await tester.pump();
      await tester.tap(find.textContaining('Download Excel'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();
      expect(saved, ['Bedspace-Report-2026.xlsx']);
      expect(find.textContaining('report downloaded'), findsOneWidget);
    });
  }
}
