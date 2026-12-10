import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../data/models/expense_model.dart';
import '../../data/models/property_financials.dart';
import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import '../widgets/add_expense_form.dart';
import '../widgets/page_status.dart';
import '../widgets/room_edit_sheet.dart';
import '../widgets/employee_mark_chip.dart';

const _ink = AppTheme.textColor;
const _muted = AppTheme.secondaryTextColor;
const _line = Color(0xFFEBEBEB);
const _page = Color(0xFFF7F7F7);
const _income = AppTheme.successColor;
const _cost = AppTheme.errorColor;
const _maxWidth = 760.0;

final _whole = NumberFormat('#,##0');
String _aed(double v) => 'د.إ ${_whole.format(v.round())}';
String _signed(double v) => '${v < 0 ? '−' : ''}${_aed(v.abs())}';
String _monthKey(DateTime d) => DateFormat('yyyy-MM').format(d);

enum _Span { month, year, all }

enum _Kind { all, income, expenses }

/// One line in the ledger: a payment received or an expense paid.
class _Entry {
  final String title, subtitle, roomId, month;
  final DateTime date;
  final double amount;
  final ExpenseModel? expense;
  final String? tenantId;
  const _Entry({
    required this.title,
    required this.subtitle,
    required this.roomId,
    required this.month,
    required this.date,
    required this.amount,
    this.expense,
    this.tenantId,
  });
  bool get isIncome => expense == null;
}

/// Income, expenses and net for one room (with its subrooms), by period.
class RoomExpensesScreen extends StatefulWidget {
  final RoomModel room;

  const RoomExpensesScreen({super.key, required this.room});

  @override
  State<RoomExpensesScreen> createState() => _RoomExpensesScreenState();
}

class _RoomExpensesScreenState extends State<RoomExpensesScreen> {
  final DateTime _today = DateTime.now();
  _Span _span = _Span.month;
  _Kind _kind = _Kind.all;
  late DateTime _anchor = DateTime(_today.year, _today.month);

  // Entries are rebuilt only when the workspace data changes.
  ManagementLoaded? _source;
  List<_Entry> _entries = const [];
  Set<String> _roomIds = const {};

  RoomModel _currentRoom(ManagementLoaded? state) =>
      state?.rooms.where((r) => r.roomId == widget.room.roomId).firstOrNull ??
      widget.room;

  void _rebuild(ManagementLoaded state) {
    if (identical(state, _source)) return;
    _source = state;
    final report = PropertyFinancials(
        rooms: state.rooms,
        tenants: state.tenants,
        bookings: state.bookings,
        payments: state.payments,
        expenses: state.expenses);
    _roomIds = report.roomIds(roomId: widget.room.roomId);
    final roomNames = {
      for (final r in state.rooms) r.roomId: r.displayName(state.rooms)
    };
    final payers = {
      for (final b in state.bookings) b.bookingId: b.toTenant(),
      for (final t in state.tenants)
        if (t.tenantId != null) t.tenantId!: t,
    };
    final tenantIds = {for (final t in state.tenants) t.tenantId};
    final hasSubrooms = _roomIds.length > 1;
    String place(String roomId) =>
        hasSubrooms ? '${roomNames[roomId] ?? 'Room'} · ' : '';

    _entries = [
      for (final p in state.payments)
        if (payers[p.tenantId] case final tenant?
            when _roomIds.contains(tenant.roomId) && p.amount.isFinite)
          _Entry(
            title: tenant.tenantName,
            subtitle:
                '${place(tenant.roomId)}${p.isExtra ? p.label : 'Rent'} for ${_monthLabel(p.paymentMonth)}',
            roomId: tenant.roomId,
            month: p.paymentMonth,
            date: p.paidDate,
            amount: p.amount,
            tenantId: tenantIds.contains(p.tenantId) ? p.tenantId : null,
          ),
      for (final e in state.expenses)
        if (_roomIds.contains(e.roomId) && e.amount.isFinite)
          _Entry(
            title: e.displayName,
            subtitle:
                '${place(e.roomId)}${e.displayName == e.categoryName ? '' : '${e.categoryName} · '}'
                '${DateFormat('d MMM yyyy').format(e.date)}',
            roomId: e.roomId,
            month: _monthKey(e.date),
            date: e.date,
            amount: e.amount,
            expense: e,
          ),
    ]..sort((a, b) => b.date.compareTo(a.date));
  }

  static String _monthLabel(String key) {
    final date = DateTime.tryParse('$key-01');
    return date == null ? key : DateFormat('MMM yyyy').format(date);
  }

  /// Payments follow their rent month, expenses their date, as on the
  /// portfolio page.
  bool _inSpan(_Entry e) => switch (_span) {
        _Span.month => e.month == _monthKey(_anchor),
        _Span.year => e.month.startsWith('${_anchor.year}-'),
        _Span.all => true,
      };

  String get _spanLabel => switch (_span) {
        _Span.month => DateFormat('MMMM yyyy').format(_anchor),
        _Span.year => '${_anchor.year}',
        _Span.all => 'All time',
      };

  bool get _canGoForward => switch (_span) {
        _Span.month => _anchor.isBefore(DateTime(_today.year, _today.month)),
        _Span.year => _anchor.year < _today.year,
        _Span.all => false,
      };

  void _step(int direction) => setState(() {
        _anchor = _span == _Span.year
            ? DateTime(_anchor.year + direction, _anchor.month)
            : DateTime(_anchor.year, _anchor.month + direction);
      });

  void _openMonth(DateTime month) => setState(() {
        _span = _Span.month;
        _anchor = month;
      });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        backgroundColor: _page,
        titleSpacing: 0,
        title: BlocBuilder<ManagementBloc, ManagementState>(
          builder: (context, state) {
            final loaded = state is ManagementLoaded ? state : null;
            final room = _currentRoom(loaded);
            final building = loaded?.buildings
                .where((b) => b.buildingId == room.buildingId)
                .firstOrNull
                ?.buildingName;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Income & expenses'),
                Text(
                  [
                    room.displayName(loaded?.rooms ?? const []),
                    if (building != null) building,
                  ].join(' · '),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: _muted, fontSize: 13, fontWeight: FontWeight.w400),
                ),
              ],
            );
          },
        ),
        actions: [
          IconButton(
            tooltip: 'Edit room',
            icon: const Icon(CupertinoIcons.pencil),
            onPressed: () {
              final state = context.read<ManagementBloc>().state;
              final room =
                  _currentRoom(state is ManagementLoaded ? state : null);
              showRoomEditSheet(context, room,
                  onDelete: () => _confirmDeleteRoom(context, room));
            },
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            showAddExpenseForm(context, roomId: widget.room.roomId),
        backgroundColor: AppTheme.primaryColor,
        foregroundColor: Colors.white,
        icon: const Icon(CupertinoIcons.add),
        label: const Text('Add expense'),
      ),
      body: SafeArea(
        child: BlocBuilder<ManagementBloc, ManagementState>(
          builder: (context, state) {
            if (state is! ManagementLoaded) return const SkeletonDashboard();
            _rebuild(state);
            final inSpan = _entries.where(_inSpan).toList();
            final income = inSpan
                .where((e) => e.isIncome)
                .fold(0.0, (s, e) => s + e.amount);
            final spent = inSpan
                .where((e) => !e.isIncome)
                .fold(0.0, (s, e) => s + e.amount);
            final shown = inSpan
                .where((e) => switch (_kind) {
                      _Kind.all => true,
                      _Kind.income => e.isIncome,
                      _Kind.expenses => !e.isIncome,
                    })
                .toList();

            return LayoutBuilder(builder: (context, box) {
              final side = math.max(16.0, (box.maxWidth - _maxWidth) / 2);
              return CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(side, 4, side, 0),
                    sliver: SliverList.list(children: [
                      _periodBar(),
                      const SizedBox(height: 12),
                      _Summary(income: income, expenses: spent),
                      const SizedBox(height: 12),
                      _Trend(
                        entries: _entries,
                        end: _span == _Span.year
                            ? DateTime(_anchor.year, 12)
                            : _span == _Span.all
                                ? DateTime(_today.year, _today.month)
                                : _anchor,
                        months: _span == _Span.year ? 12 : 6,
                        selected: _span == _Span.month ? _anchor : null,
                        onSelect: _openMonth,
                      ),
                      if (spent > 0) ...[
                        const SizedBox(height: 12),
                        _Breakdown(expenses: [
                          for (final e in inSpan)
                            if (e.expense != null) e.expense!
                        ]),
                      ],
                      const SizedBox(height: 20),
                      _ledgerHeader(inSpan),
                      const SizedBox(height: 4),
                      Text(
                        _roomIds.length > 1
                            ? 'Includes this room and its ${_roomIds.length - 1} '
                                'subroom${_roomIds.length == 2 ? '' : 's'}. '
                                'Payments count in their rent month.'
                            : 'Payments count in their rent month; expenses on '
                                'their date.',
                        style: const TextStyle(color: _muted, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                    ]),
                  ),
                  if (shown.isEmpty)
                    SliverToBoxAdapter(child: _empty())
                  else
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(side, 0, side, 100),
                      sliver: _Ledger(
                        entries: shown,
                        groupByMonth: _span != _Span.month,
                        onDelete: (e) => _confirmDeleteExpense(context, e),
                        onOpenTenant: (id) => context.push(
                            '/tenants/${Uri.encodeComponent(id)}/rent-balance'),
                      ),
                    ),
                ],
              );
            });
          },
        ),
      ),
    );
  }

  Widget _periodBar() => Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _line)),
        child: Column(children: [
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<_Span>(
              segments: const [
                ButtonSegment(value: _Span.month, label: Text('Month')),
                ButtonSegment(value: _Span.year, label: Text('Year')),
                ButtonSegment(value: _Span.all, label: Text('All time')),
              ],
              selected: {_span},
              showSelectedIcon: false,
              onSelectionChanged: (s) => setState(() => _span = s.single),
              style: SegmentedButton.styleFrom(
                selectedBackgroundColor: _ink,
                selectedForegroundColor: Colors.white,
                side: const BorderSide(color: _line),
                visualDensity: VisualDensity.compact,
              ),
            ),
          ),
          if (_span != _Span.all)
            Row(children: [
              IconButton(
                tooltip:
                    _span == _Span.year ? 'Previous year' : 'Previous month',
                icon: const Icon(CupertinoIcons.chevron_left, size: 18),
                onPressed: () => _step(-1),
              ),
              Expanded(
                child: Text(_spanLabel,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: _ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
              IconButton(
                tooltip: _span == _Span.year ? 'Next year' : 'Next month',
                icon: const Icon(CupertinoIcons.chevron_right, size: 18),
                onPressed: _canGoForward ? () => _step(1) : null,
              ),
            ]),
        ]),
      );

  Widget _ledgerHeader(List<_Entry> inSpan) {
    final counts = {
      _Kind.all: inSpan.length,
      _Kind.income: inSpan.where((e) => e.isIncome).length,
      _Kind.expenses: inSpan.where((e) => !e.isIncome).length,
    };
    const labels = {
      _Kind.all: 'All',
      _Kind.income: 'Income',
      _Kind.expenses: 'Expenses',
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Transactions',
          style: TextStyle(
              color: _ink, fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: 8),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(children: [
          for (final k in _Kind.values)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('${labels[k]} ${counts[k]}'),
                selected: _kind == k,
                onSelected: (_) => setState(() => _kind = k),
                selectedColor: _ink,
                backgroundColor: Colors.white,
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                labelStyle: TextStyle(
                    fontSize: 12, color: _kind == k ? Colors.white : _ink),
                shape: const StadiumBorder(),
                side: const BorderSide(color: _line),
              ),
            ),
        ]),
      ),
    ]);
  }

  Widget _empty() {
    final (title, message) = switch (_kind) {
      _Kind.income => (
          'No income in $_spanLabel',
          'Rent payments for tenants in this room show here.'
        ),
      _Kind.expenses => (
          'No expenses in $_spanLabel',
          'Record bills, repairs and other costs with Add expense.'
        ),
      _Kind.all => (
          'Nothing recorded in $_spanLabel',
          'Payments and expenses for this room show here.'
        ),
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 100),
      child: Column(children: [
        const Icon(CupertinoIcons.doc_text, size: 36, color: _muted),
        const SizedBox(height: 12),
        Text(title,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(message,
            textAlign: TextAlign.center,
            style: const TextStyle(color: _muted, height: 1.4)),
        if (_span != _Span.all) ...[
          const SizedBox(height: 4),
          TextButton(
            onPressed: () => setState(() => _span = _Span.all),
            child: const Text('Show all time'),
          ),
        ],
      ]),
    );
  }

  Future<void> _confirmDeleteExpense(BuildContext context, _Entry entry) async {
    final expense = entry.expense!;
    final bloc = context.read<ManagementBloc>();
    final messenger = ScaffoldMessenger.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this expense?'),
        content: Text('${expense.displayName} · ${_aed(expense.amount)} on '
            '${DateFormat('d MMM yyyy').format(expense.date)} will be removed. '
            'This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true || expense.id == null) return;
    bloc.add(DeleteExpense(expense.id!));
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Expense deleted.')));
  }

  Future<void> _confirmDeleteRoom(BuildContext context, RoomModel room) async {
    final bloc = context.read<ManagementBloc>();
    final state = bloc.state;
    if (state is ManagementLoaded &&
        state.rooms.any((child) => child.parentRoomId == room.roomId)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Remove the subrooms before deleting this room.')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete room ${room.roomNumber}?'),
        content: const Text('This cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Delete')),
        ],
      ),
    );
    if (ok == true && room.roomId != null) bloc.add(DeleteRoom(room.roomId!));
  }
}

/// Net result with income and expenses side by side.
class _Summary extends StatelessWidget {
  final double income, expenses;
  const _Summary({required this.income, required this.expenses});

  @override
  Widget build(BuildContext context) {
    final net = income - expenses;
    final total = income + expenses;
    final margin = income > 0 ? (net / income * 100).round() : null;
    return _Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Net', style: TextStyle(color: _muted, fontSize: 13)),
              const SizedBox(height: 2),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(_signed(net),
                    style: TextStyle(
                        color: net < 0 ? _cost : _ink,
                        fontSize: 30,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -.5)),
              ),
            ]),
          ),
          if (margin != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                  color: (net < 0 ? _cost : _income).withValues(alpha: .1),
                  borderRadius: BorderRadius.circular(20)),
              child: Text('$margin% margin',
                  style: TextStyle(
                      color: net < 0 ? _cost : _income,
                      fontSize: 12,
                      fontWeight: FontWeight.w700)),
            ),
        ]),
        const SizedBox(height: 14),
        // Share of money in versus money out.
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: total <= 0
                ? const ColoredBox(color: Color(0xFFEDEDED))
                : Row(children: [
                    if (income > 0)
                      Expanded(
                          flex: (income / total * 1000).round().clamp(1, 1000),
                          child: const ColoredBox(color: _income)),
                    if (income > 0 && expenses > 0) const SizedBox(width: 2),
                    if (expenses > 0)
                      Expanded(
                          flex:
                              (expenses / total * 1000).round().clamp(1, 1000),
                          child: const ColoredBox(color: _cost)),
                  ]),
          ),
        ),
        const SizedBox(height: 14),
        Row(children: [
          _figure('Income', income, _income, CupertinoIcons.arrow_down_left),
          Container(width: 1, height: 36, color: _line),
          const SizedBox(width: 14),
          _figure('Expenses', expenses, _cost, CupertinoIcons.arrow_up_right),
        ]),
      ]),
    );
  }

  Widget _figure(String label, double value, Color color, IconData icon) =>
      Expanded(
        child: Row(children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(
                color: color.withValues(alpha: .1), shape: BoxShape.circle),
            child: Icon(icon, size: 15, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(_aed(value),
                    style: const TextStyle(
                        color: _ink,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        ]),
      );
}

/// Income and expenses per month, ending at [end]. Tap a month to open it.
class _Trend extends StatelessWidget {
  final List<_Entry> entries;
  final DateTime end;
  final int months;
  final DateTime? selected;
  final ValueChanged<DateTime> onSelect;
  const _Trend(
      {required this.entries,
      required this.end,
      required this.months,
      required this.selected,
      required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final keys = [
      for (var i = months - 1; i >= 0; i--) DateTime(end.year, end.month - i)
    ];
    final totals = {
      for (final k in keys) _monthKey(k): [0.0, 0.0]
    };
    for (final e in entries) {
      final t = totals[e.month];
      if (t != null) t[e.isIncome ? 0 : 1] += e.amount;
    }
    final peak = totals.values
        .expand((t) => t)
        .fold<double>(0, (a, b) => math.max(a, b));
    if (peak <= 0) return const SizedBox.shrink();

    return _Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 6,
              children: [
                Text('Last $months months',
                    style: const TextStyle(
                        color: _ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  _legend('Income', _income),
                  const SizedBox(width: 12),
                  _legend('Expenses', _cost),
                ]),
              ]),
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 120,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            for (final k in keys)
              Expanded(
                child: Semantics(
                  button: true,
                  label: '${DateFormat('MMMM yyyy').format(k)}: income '
                      '${_aed(totals[_monthKey(k)]![0])}, expenses '
                      '${_aed(totals[_monthKey(k)]![1])}',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => onSelect(k),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                          color: selected == k ? const Color(0xFFF2F2F2) : null,
                          borderRadius: BorderRadius.circular(6)),
                      child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    _bar(totals[_monthKey(k)]![0] / peak,
                                        _income),
                                    const SizedBox(width: 2),
                                    _bar(
                                        totals[_monthKey(k)]![1] / peak, _cost),
                                  ]),
                            ),
                            const SizedBox(height: 6),
                            Text(
                                months > 6
                                    ? DateFormat('MMMMM').format(k)
                                    : DateFormat('MMM').format(k),
                                style: TextStyle(
                                    fontSize: 11,
                                    color: selected == k ? _ink : _muted,
                                    fontWeight: selected == k
                                        ? FontWeight.w700
                                        : FontWeight.w400)),
                          ]),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }

  Widget _bar(double share, Color color) => Flexible(
        child: FractionallySizedBox(
          heightFactor: share <= 0 ? 0.015 : math.max(share, 0.03),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 12),
            decoration: BoxDecoration(
                color: share <= 0 ? const Color(0xFFE6E6E6) : color,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(3))),
          ),
        ),
      );

  Widget _legend(String label, Color color) => Row(children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(2))),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
      ]);
}

/// Where the money went, largest category first.
class _Breakdown extends StatelessWidget {
  final List<ExpenseModel> expenses;
  const _Breakdown({required this.expenses});

  @override
  Widget build(BuildContext context) {
    final byType = <ExpenseType, double>{};
    final labels = <ExpenseType, String>{};
    for (final e in expenses) {
      byType[e.expenseType] = (byType[e.expenseType] ?? 0) + e.amount;
      labels[e.expenseType] ??= e.expenseType == ExpenseType.sewa
          ? 'Electricity & water'
          : e.categoryName;
    }
    final total = byType.values.fold(0.0, (a, b) => a + b);
    final rows = byType.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return _Panel(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Where the money went',
            style: TextStyle(
                color: _ink, fontSize: 14, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
        for (final r in rows) ...[
          Row(children: [
            Icon(_typeIcon(r.key), size: 16, color: _typeColor(r.key)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(labels[r.key]!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _ink, fontSize: 13)),
            ),
            Text(_aed(r.value),
                style: const TextStyle(
                    color: _ink, fontSize: 13, fontWeight: FontWeight.w600)),
            SizedBox(
              width: 44,
              child: Text('${(r.value / total * 100).round()}%',
                  textAlign: TextAlign.end,
                  style: const TextStyle(color: _muted, fontSize: 12)),
            ),
          ]),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: r.value / total,
              minHeight: 5,
              color: _typeColor(r.key),
              backgroundColor: const Color(0xFFF0F0F0),
            ),
          ),
          if (r != rows.last) const SizedBox(height: 12),
        ],
      ]),
    );
  }
}

/// Transactions, newest first, with a heading per day or per month.
class _Ledger extends StatelessWidget {
  final List<_Entry> entries;
  final bool groupByMonth;
  final ValueChanged<_Entry> onDelete;
  final ValueChanged<String> onOpenTenant;
  const _Ledger(
      {required this.entries,
      required this.groupByMonth,
      required this.onDelete,
      required this.onOpenTenant});

  String _group(_Entry e) => groupByMonth
      ? DateFormat('MMMM yyyy').format(e.date)
      : DateFormat('EEE, d MMM').format(e.date);

  @override
  Widget build(BuildContext context) {
    // Flatten into heading + group card pairs so the list stays lazy.
    final groups = <(String, List<_Entry>)>[];
    for (final e in entries) {
      final key = _group(e);
      if (groups.isEmpty || groups.last.$1 != key) groups.add((key, []));
      groups.last.$2.add(e);
    }
    return SliverList.builder(
      itemCount: groups.length,
      itemBuilder: (context, i) {
        final (label, items) = groups[i];
        final net =
            items.fold(0.0, (s, e) => s + (e.isIncome ? e.amount : -e.amount));
        return Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
              child: Row(children: [
                Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          color: _muted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                ),
                Text('${net >= 0 ? '+' : ''}${_signed(net)}',
                    style: const TextStyle(color: _muted, fontSize: 12)),
              ]),
            ),
            _Panel(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (final (j, e) in items.indexed) ...[
                  if (j > 0) const Divider(height: 1, indent: 62, color: _line),
                  _EntryTile(
                    entry: e,
                    onDelete: () => onDelete(e),
                    onOpenTenant: e.tenantId == null
                        ? null
                        : () => onOpenTenant(e.tenantId!),
                  ),
                ],
              ]),
            ),
          ]),
        );
      },
    );
  }
}

class _EntryTile extends StatelessWidget {
  final _Entry entry;
  final VoidCallback onDelete;
  final VoidCallback? onOpenTenant;
  const _EntryTile(
      {required this.entry, required this.onDelete, this.onOpenTenant});

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final type = e.expense?.expenseType;
    final color = type == null ? _income : _typeColor(type);
    final icon =
        type == null ? CupertinoIcons.arrow_down_left : _typeIcon(type);
    return InkWell(
      onTap: e.isIncome ? onOpenTenant : null,
      onLongPress: e.isIncome ? null : onDelete,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
                color: color.withValues(alpha: .1), shape: BoxShape.circle),
            child: Icon(icon, size: 17, color: color),
          ),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(e.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: _ink, fontSize: 14, fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                  e.isIncome
                      ? '${e.subtitle} · paid ${DateFormat('d MMM').format(e.date)}'
                      : e.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: _muted, fontSize: 12)),
              if (e.expense != null) EmployeeMarkChip.expense(e.expense!.id),
            ]),
          ),
          const SizedBox(width: 8),
          Text('${e.isIncome ? '+' : '−'}${_aed(e.amount)}',
              style: TextStyle(
                  color: e.isIncome ? _income : _ink,
                  fontSize: 14,
                  fontWeight: FontWeight.w700)),
          if (e.isIncome)
            SizedBox(
              width: 40,
              child: onOpenTenant == null
                  ? null
                  : const Icon(CupertinoIcons.chevron_right,
                      size: 14, color: _muted),
            )
          else
            PopupMenuButton<String>(
              tooltip: 'Expense actions',
              icon: const Icon(CupertinoIcons.ellipsis_vertical,
                  size: 18, color: _muted),
              onSelected: (_) => onDelete(),
              itemBuilder: (_) => const [
                PopupMenuItem(
                  value: 'delete',
                  child: Row(children: [
                    Icon(CupertinoIcons.trash, size: 18, color: _cost),
                    SizedBox(width: 10),
                    Text('Delete expense', style: TextStyle(color: _cost)),
                  ]),
                ),
              ],
            ),
        ]),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  final Widget child;
  final EdgeInsets padding;
  const _Panel({required this.child, this.padding = const EdgeInsets.all(16)});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _line)),
        clipBehavior: Clip.antiAlias,
        child: Padding(padding: padding, child: child),
      );
}

Color _typeColor(ExpenseType type) => switch (type) {
      ExpenseType.rent => const Color(0xFF3B6FD8),
      ExpenseType.sewa => const Color(0xFFD98A00),
      ExpenseType.maintenance => const Color(0xFF8B5CF6),
      ExpenseType.internet => const Color(0xFF4F5BD5),
      ExpenseType.cleaning => AppTheme.secondaryColor,
      ExpenseType.refund => AppTheme.errorColor,
      ExpenseType.other => const Color(0xFF64748B),
    };

IconData _typeIcon(ExpenseType type) => switch (type) {
      ExpenseType.rent => CupertinoIcons.house,
      ExpenseType.sewa => CupertinoIcons.bolt,
      ExpenseType.maintenance => CupertinoIcons.hammer,
      ExpenseType.internet => CupertinoIcons.wifi,
      ExpenseType.cleaning => CupertinoIcons.sparkles,
      ExpenseType.refund => CupertinoIcons.arrow_uturn_left,
      ExpenseType.other => CupertinoIcons.tag,
    };
