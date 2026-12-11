import 'dart:math' as math;

import 'package:intl/intl.dart';

import '../models/booking_model.dart';
import '../models/building_model.dart';
import '../models/expense_model.dart';
import '../models/month_financials.dart';
import '../models/payment_model.dart';
import '../models/room_model.dart';
import '../models/tenant_model.dart';
import 'workspace_report.dart';
import 'app_currency.dart';

/// A span of whole days, inclusive at both ends.
class ReportPeriod {
  final DateTime start;
  final DateTime end;
  final String label;

  ReportPeriod._(DateTime from, DateTime to, this.label)
      : start = DateTime(from.year, from.month, from.day),
        end = DateTime(to.year, to.month, to.day);

  factory ReportPeriod.month(int year, int month) => ReportPeriod._(
      DateTime(year, month),
      DateTime(year, month + 1, 0),
      DateFormat('MMMM yyyy').format(DateTime(year, month)));

  factory ReportPeriod.quarter(int year, int quarter) {
    final first = (quarter - 1) * 3 + 1;
    return ReportPeriod._(
        DateTime(year, first), DateTime(year, first + 3, 0), 'Q$quarter $year');
  }

  factory ReportPeriod.year(int year) =>
      ReportPeriod._(DateTime(year), DateTime(year, 12, 31), '$year');

  factory ReportPeriod.range(DateTime from, DateTime to) {
    if (to.isBefore(from)) (from, to) = (to, from);
    final f = DateFormat('d MMM yyyy');
    return ReportPeriod._(from, to, '${f.format(from)} – ${f.format(to)}');
  }

  bool contains(DateTime date) {
    final day = DateTime(date.year, date.month, date.day);
    return !day.isBefore(start) && !day.isAfter(end);
  }

  /// Whether the period covers each of its months from first to last day.
  bool get wholeMonths =>
      start.day == 1 && DateTime(end.year, end.month, end.day + 1).day == 1;

  /// Every rent month (yyyy-MM) the period touches, oldest first.
  List<String> get months => [
        for (var m = DateTime(start.year, start.month);
            !m.isAfter(end);
            m = DateTime(m.year, m.month + 1))
          DateFormat('yyyy-MM').format(m),
      ];

  /// A short form for file names, e.g. 2026-03 or 2026-01-05_2026-02-10.
  String get slug {
    final d = DateFormat('yyyy-MM-dd');
    if (wholeMonths && months.length == 1) return months.single;
    if (wholeMonths &&
        start.month == 1 &&
        end.month == 12 &&
        start.year == end.year) {
      return '${start.year}';
    }
    return '${d.format(start)}_${d.format(end)}';
  }

  @override
  bool operator ==(Object other) =>
      other is ReportPeriod && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}

/// Parts of the report a person can switch on or off.
enum ReportSection {
  summary('Summary', 'Totals for the whole period'),
  monthly('Month by month', 'Rent due, collected, expenses and net per month'),
  properties('By property', 'How each building performed'),
  rent('Rent collection', 'Every tenant’s rent, payments and balance'),
  payments('Payments received', 'Each payment received in the period'),
  expenses('Expenses', 'Each expense and refund in the period'),
  movements('Move-ins and check-outs', 'Tenants who arrived or left');

  final String label;
  final String description;
  const ReportSection(this.label, this.description);
}

/// The headline figures shown on screen and in the Summary table.
class ReportTotals {
  final double rentDue, collected, outstanding, expenses, refunds, received;

  /// Part of [collected] that was extra payments (parking…), not rent.
  final double extras;
  final int tenants, moveIns, checkOuts;
  const ReportTotals({
    required this.rentDue,
    required this.collected,
    required this.outstanding,
    required this.expenses,
    required this.refunds,
    required this.received,
    required this.tenants,
    required this.moveIns,
    required this.checkOuts,
    this.extras = 0,
  });

  double get net => _money(collected - expenses - refunds);
  double get collectionRate =>
      rentDue <= 0 ? 0 : (math.min(collected - extras, rentDue) / rentDue);
}

double _money(double value) => (value * 100).roundToDouble() / 100;

/// A period report built from the workspace data.
///
/// Rent figures (due, collected, outstanding) are counted per rent month, the
/// same way the Financials page does. Payments received, expenses and refunds
/// are counted by the date they happened, within the period.
class PeriodReport {
  final ReportPeriod period;
  final ReportTotals totals;
  final Map<ReportSection, ReportTable> tables;
  final DateTime generatedAt;

  PeriodReport._(this.period, this.totals, this.tables, this.generatedAt);

  String get title => 'Bedspace report · ${period.label}';

  List<ReportTable> tablesFor(Iterable<ReportSection> sections) => [
        for (final section in ReportSection.values)
          if (sections.contains(section)) tables[section]!,
      ];

  static PeriodReport build({
    required ReportPeriod period,
    required List<BuildingModel> buildings,
    required List<RoomModel> rooms,
    required List<TenantModel> tenants,
    required List<PaymentModel> payments,
    required List<ExpenseModel> expenses,
    List<BookingModel> bookings = const [],
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final day = DateFormat('d MMM yyyy');
    final monthName = DateFormat('MMM yyyy');

    final buildingNames = {
      for (final b in buildings) b.buildingId: b.buildingName
    };
    final roomsById = {for (final r in rooms) r.roomId: r};
    String roomName(String id) =>
        roomsById[id]?.displayName(rooms) ?? (id.isEmpty ? '' : 'Unknown room');
    String buildingOfRoom(String roomId) =>
        buildingNames[roomsById[roomId]?.buildingId] ?? 'Unassigned';
    String buildingName(String id) => buildingNames[id] ?? 'Unassigned';

    // Who a payment belongs to: a tenant, or a booking's deposit.
    final tenantsById = {
      for (final t in tenants)
        if (t.tenantId != null) t.tenantId!: t
    };
    final bookingsById = {for (final b in bookings) b.bookingId: b};
    String payerName(String id) =>
        tenantsById[id]?.tenantName ??
        bookingsById[id]?.tenantName ??
        'Unknown tenant';
    String payerBuilding(String id) => buildingName(
        tenantsById[id]?.buildingId ?? bookingsById[id]?.buildingId ?? '');
    String payerRoom(String id) =>
        roomName(tenantsById[id]?.roomId ?? bookingsById[id]?.roomId ?? '');

    final inPeriodExpenses = expenses
        .where((e) => e.amount.isFinite && period.contains(e.date))
        .toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    bool isRefund(ExpenseModel e) => e.expenseType == ExpenseType.refund;

    // Month by month.
    final monthRows = <List<Object>>[];
    final rentRows = <List<Object>>[];
    final byProperty = <String, _PropertyTotals>{};
    _PropertyTotals property(String name) =>
        byProperty.putIfAbsent(name, _PropertyTotals.new);
    double rentDue = 0, collected = 0, outstanding = 0, extras = 0;

    for (final month in period.months) {
      final f = MonthFinancials.build(
        month: month,
        tenants: tenants,
        payments: payments,
        rooms: rooms,
        buildings: buildings,
        expenses: const [],
        bookings: bookings,
        now: today,
      );
      final monthExpenses = inPeriodExpenses
          .where((e) => DateFormat('yyyy-MM').format(e.date) == month);
      final spent = _money(monthExpenses
          .where((e) => !isRefund(e))
          .fold(0.0, (s, e) => s + e.amount));
      final refunded = _money(
          monthExpenses.where(isRefund).fold(0.0, (s, e) => s + e.amount));
      rentDue += f.expected;
      collected += f.collected;
      extras += payments
          .where(
              (p) => p.isExtra && p.paymentMonth == month && p.amount.isFinite)
          .fold(0.0, (s, p) => s + p.amount);
      outstanding += f.outstanding;
      monthRows.add([
        monthName.format(DateTime.parse('$month-01')),
        f.expected,
        f.collected,
        f.outstanding,
        spent,
        refunded,
        _money(f.collected - spent - refunded),
      ]);

      for (final s in f.tenants) {
        final p = property(buildingName(s.tenant.buildingId));
        p.tenantIds.add(s.tenant.tenantId ?? s.tenant.tenantName);
        p.rentDue += s.rentAmount;
        p.outstanding += s.balance;
        rentRows.add([
          monthName.format(DateTime.parse('$month-01')),
          s.tenant.tenantName,
          s.tenant.phone,
          s.buildingName ?? '',
          s.roomNumber ?? '',
          s.rentAmount,
          s.paidAmount,
          s.balance,
          switch (s.status) {
            PaymentStatus.paid => s.credit > 0 ? 'Paid (credit)' : 'Paid',
            PaymentStatus.partial =>
              s.isLate(today) ? 'Partly paid, overdue' : 'Partly paid',
            PaymentStatus.overdue => 'Overdue',
            PaymentStatus.upcoming => 'Not yet due',
          },
          day.format(s.dueDate),
          s.paidDate == null ? '' : day.format(s.paidDate!),
        ]);
      }
      for (final payment in payments) {
        if (payment.paymentMonth != month || !payment.amount.isFinite) continue;
        property(payerBuilding(payment.tenantId)).collected += payment.amount;
      }
    }
    for (final e in inPeriodExpenses) {
      final p = property(buildingOfRoom(e.roomId));
      if (isRefund(e)) {
        p.refunds += e.amount;
      } else {
        p.expenses += e.amount;
      }
    }

    // Payments by the day they were received.
    final received = payments
        .where((p) => p.amount.isFinite && period.contains(p.paidDate))
        .toList()
      ..sort((a, b) => a.paidDate.compareTo(b.paidDate));

    // Arrivals and departures.
    final movements = <(DateTime, List<Object>)>[
      for (final t in tenants)
        if (period.contains(t.joiningDate))
          (
            t.joiningDate,
            [
              day.format(t.joiningDate),
              'Moved in',
              t.tenantName,
              t.phone,
              buildingName(t.buildingId),
              roomName(t.roomId),
              t.rentAmount,
            ]
          ),
      for (final t in tenants)
        if (t.checkoutDate != null && period.contains(t.checkoutDate!))
          (
            t.checkoutDate!,
            [
              day.format(t.checkoutDate!),
              t.checkoutDate!.isAfter(today) ? 'Leaving' : 'Checked out',
              t.tenantName,
              t.phone,
              buildingName(t.buildingId),
              roomName(t.roomId),
              t.rentAmount,
            ]
          ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));

    // Living there at some point during the period.
    final staying = tenants.where((t) {
      final joined =
          DateTime(t.joiningDate.year, t.joiningDate.month, t.joiningDate.day);
      final left = t.checkoutDate;
      return !joined.isAfter(period.end) &&
          (left == null ||
              !DateTime(left.year, left.month, left.day)
                  .isBefore(period.start));
    }).length;

    final spentTotal = _money(inPeriodExpenses
        .where((e) => !isRefund(e))
        .fold(0.0, (s, e) => s + e.amount));
    final refundTotal = _money(
        inPeriodExpenses.where(isRefund).fold(0.0, (s, e) => s + e.amount));
    final totals = ReportTotals(
      rentDue: _money(rentDue),
      collected: _money(collected),
      extras: _money(extras),
      outstanding: _money(outstanding),
      expenses: spentTotal,
      refunds: refundTotal,
      received: _money(received.fold(0.0, (s, p) => s + p.amount)),
      tenants: staying,
      moveIns: movements.where((m) => m.$2[1] == 'Moved in').length,
      checkOuts: movements.where((m) => m.$2[1] != 'Moved in').length,
    );

    final firstMonth =
        monthName.format(DateTime.parse('${period.months.first}-01'));
    final lastMonth =
        monthName.format(DateTime.parse('${period.months.last}-01'));
    final summary = <List<Object>>[
      ['Period', period.label],
      ['Generated', DateFormat('d MMM yyyy, HH:mm').format(today)],
      [
        'Rent months counted',
        firstMonth == lastMonth ? firstMonth : '$firstMonth – $lastMonth'
      ],
      ['Rent due (${AppCurrency.code})', totals.rentDue],
      [
        'Rent collected (${AppCurrency.code})',
        _money(totals.collected - totals.extras)
      ],
      if (totals.extras > 0)
        ['Extra payments (${AppCurrency.code})', totals.extras],
      ['Outstanding (${AppCurrency.code})', totals.outstanding],
      [
        'Collection rate',
        '${(totals.collectionRate * 100).toStringAsFixed(1)}%'
      ],
      ['Expenses (${AppCurrency.code})', totals.expenses],
      ['Refunds (${AppCurrency.code})', totals.refunds],
      ['Net income (${AppCurrency.code})', totals.net],
      ['Payments received in period (${AppCurrency.code})', totals.received],
      ['Tenants during period', totals.tenants],
      ['Move-ins', totals.moveIns],
      ['Check-outs', totals.checkOuts],
      if (!period.wholeMonths)
        [
          'Note',
          'Rent figures cover each whole month the period touches. Payments '
              'received, expenses and refunds count only dates inside the period.'
        ],
    ];

    final propertyNames = byProperty.keys.toList()..sort();
    final tables = {
      ReportSection.summary: ReportTable(
          'Summary',
          const [
            'Item',
            'Value'
          ],
          // Mixed text and money: keep the currency label on the row instead.
          [
            for (final row in summary)
              [
                row[0],
                row[1] is double
                    ? NumberFormat('#,##0.00').format(row[1])
                    : row[1]
              ]
          ]),
      ReportSection.monthly: ReportTable(
          'Month by month',
          [
            'Month',
            'Rent due (${AppCurrency.code})',
            'Collected (${AppCurrency.code})',
            'Outstanding (${AppCurrency.code})',
            'Expenses (${AppCurrency.code})',
            'Refunds (${AppCurrency.code})',
            'Net (${AppCurrency.code})',
          ],
          monthRows),
      ReportSection.properties: ReportTable('By property', [
        'Property',
        'Tenants',
        'Rent due (${AppCurrency.code})',
        'Collected (${AppCurrency.code})',
        'Outstanding (${AppCurrency.code})',
        'Expenses (${AppCurrency.code})',
        'Refunds (${AppCurrency.code})',
        'Net (${AppCurrency.code})',
      ], [
        for (final name in propertyNames)
          () {
            final p = byProperty[name]!;
            return <Object>[
              name,
              p.tenantIds.length,
              _money(p.rentDue),
              _money(p.collected),
              _money(p.outstanding),
              _money(p.expenses),
              _money(p.refunds),
              _money(p.collected - p.expenses - p.refunds),
            ];
          }(),
      ]),
      ReportSection.rent: ReportTable(
          'Rent collection',
          [
            'Month',
            'Tenant',
            'Phone',
            'Property',
            'Room',
            'Rent due (${AppCurrency.code})',
            'Paid (${AppCurrency.code})',
            'Balance (${AppCurrency.code})',
            'Status',
            'Due date',
            'Last paid',
          ],
          rentRows),
      ReportSection.payments: ReportTable('Payments received', [
        'Paid on',
        'Tenant',
        'Property',
        'Room',
        'For',
        'Month',
        'Amount (${AppCurrency.code})',
      ], [
        for (final p in received)
          [
            day.format(p.paidDate),
            payerName(p.tenantId),
            payerBuilding(p.tenantId),
            payerRoom(p.tenantId),
            p.isExtra ? p.label : 'Rent',
            DateTime.tryParse('${p.paymentMonth}-01') == null
                ? p.paymentMonth
                : monthName.format(DateTime.parse('${p.paymentMonth}-01')),
            p.amount,
          ],
      ]),
      ReportSection.expenses: ReportTable('Expenses', [
        'Date',
        'Property',
        'Room',
        'Category',
        'Description',
        'Tenant',
        'Amount (${AppCurrency.code})',
      ], [
        for (final e in inPeriodExpenses)
          [
            day.format(e.date),
            buildingOfRoom(e.roomId),
            roomName(e.roomId),
            e.categoryName,
            e.description?.trim() ?? '',
            e.tenantId == null || e.tenantId!.isEmpty
                ? ''
                : payerName(e.tenantId!),
            e.amount,
          ],
      ]),
      ReportSection.movements: ReportTable('Move-ins and check-outs', [
        'Date',
        'Event',
        'Tenant',
        'Phone',
        'Property',
        'Room',
        'Monthly rent (${AppCurrency.code})',
      ], [
        for (final m in movements) m.$2
      ]),
    };
    return PeriodReport._(period, totals, tables, today);
  }
}

class _PropertyTotals {
  final tenantIds = <String>{};
  double rentDue = 0, collected = 0, outstanding = 0, expenses = 0, refunds = 0;
}
