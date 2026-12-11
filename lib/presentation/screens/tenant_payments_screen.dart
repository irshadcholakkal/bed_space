import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import '../blocs/financial/financial_bloc.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/expense_model.dart';
import '../theme/app_theme.dart';
import '../widgets/add_expense_form.dart';
import '../widgets/form_sheet.dart'
    show QuickDateField, formatMoney, parseMoney;
import '../widgets/sharing_actions.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/page_status.dart';
import '../widgets/reminders.dart';
import '../../data/services/app_currency.dart';

/// Financials: one month at a time. A summary of what came in and went out,
/// then who still has to pay, who has paid, and the month's expenses.
class TenantPaymentsScreen extends StatefulWidget {
  const TenantPaymentsScreen({super.key});

  @override
  State<TenantPaymentsScreen> createState() => _TenantPaymentsScreenState();
}

const _border = Color(0xFFEBEBEB);
const _partialColor = Color(0xFFE07B00);

/// Colour and label for each payment status, used everywhere on the page.
(Color, String) _statusStyle(PaymentStatus status) => switch (status) {
      PaymentStatus.overdue => (AppTheme.errorColor, 'Overdue'),
      PaymentStatus.partial => (_partialColor, 'Partially paid'),
      PaymentStatus.upcoming => (AppTheme.secondaryTextColor, 'Not due yet'),
      PaymentStatus.paid => (AppTheme.successColor, 'Paid'),
    };

/// Rows a section shows before "Show all" when every section is on screen.
const _previewCount = 5;

/// Lists longer than this get a search box.
const _searchThreshold = 8;

/// Which part of the month the list shows. `all` shows every section.
enum _Filter { all, overdue, partial, upcoming, paid, expenses }

_Filter _filterFor(PaymentStatus status) => switch (status) {
      PaymentStatus.overdue => _Filter.overdue,
      PaymentStatus.partial => _Filter.partial,
      PaymentStatus.upcoming => _Filter.upcoming,
      PaymentStatus.paid => _Filter.paid,
    };

/// Most urgent first, so the rows visible before "Show all" matter most.
List<TenantPaymentStatus> _sorted(
    PaymentStatus status, List<TenantPaymentStatus> items) {
  final list = [...items];
  switch (status) {
    case PaymentStatus.overdue:
    case PaymentStatus.upcoming:
      // Oldest due date first; bigger balance breaks ties.
      list.sort((a, b) {
        final byDate = a.dueDate.compareTo(b.dueDate);
        return byDate != 0 ? byDate : b.balance.compareTo(a.balance);
      });
    case PaymentStatus.partial:
      list.sort((a, b) => b.balance.compareTo(a.balance));
    case PaymentStatus.paid:
      // Most recent payment first.
      list.sort((a, b) =>
          (b.paidDate ?? DateTime(0)).compareTo(a.paidDate ?? DateTime(0)));
  }
  return list;
}

String _monthKey(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}';

DateTime _monthDate(String month) {
  final parts = month.split('-');
  return DateTime(int.parse(parts[0]), int.parse(parts[1]));
}

String _formatMonth(String month) {
  try {
    return DateFormat('MMMM yyyy').format(_monthDate(month));
  } catch (_) {
    return month;
  }
}

class _TenantPaymentsScreenState extends State<TenantPaymentsScreen> {
  late String _selectedMonth = _monthKey(DateTime.now());
  _Filter _filter = _Filter.all;

  /// Sections the owner opened past the first [_previewCount] rows.
  final Set<_Filter> _expanded = {};
  final TextEditingController _search = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matchesTenant(TenantPaymentStatus t) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return t.tenant.tenantName.toLowerCase().contains(q) ||
        (t.roomNumber ?? '').toLowerCase().contains(q) ||
        (t.buildingName ?? '').toLowerCase().contains(q);
  }

  bool _matchesExpense(ExpenseModel e) {
    if (_query.isEmpty) return true;
    final q = _query.toLowerCase();
    return e.displayName.toLowerCase().contains(q) ||
        e.categoryName.toLowerCase().contains(q);
  }

  @override
  void initState() {
    super.initState();
    // Load on entry so another month's data is never shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(_selectedMonth);
    });
  }

  void _load(String month) {
    setState(() {
      _selectedMonth = month;
      _expanded.clear();
    });
    context.read<FinancialBloc>().add(FinancialLoadRequested(month: month));
  }

  void _shiftMonth(int by) {
    final date = _monthDate(_selectedMonth);
    _load(_monthKey(DateTime(date.year, date.month + by)));
  }

  bool get _isCurrentMonth => _selectedMonth == _monthKey(DateTime.now());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      body: SafeArea(
        child: BlocBuilder<FinancialBloc, FinancialState>(
          builder: (context, state) {
            if (state is! FinancialLoaded) return const SkeletonDashboard();
            final summary = state.summary;
            final groups = [
              for (final status in const [
                PaymentStatus.overdue,
                PaymentStatus.partial,
                PaymentStatus.upcoming,
                PaymentStatus.paid,
              ])
                (status, _sorted(status, summary.withStatus(status))),
            ];
            final expenses = [...state.monthExpenses]
              ..sort((a, b) => b.date.compareTo(a.date));

            // Counts on the chips are for the whole month, not the search.
            final counts = <_Filter, int>{
              for (final (status, items) in groups)
                _filterFor(status): items.length,
              _Filter.expenses: expenses.length,
            };
            // A filter whose list became empty (new month) falls back to all.
            final filter = _filter != _Filter.all && (counts[_filter] ?? 0) == 0
                ? _Filter.all
                : _filter;
            final showSearch =
                summary.tenants.length + expenses.length > _searchThreshold ||
                    _query.isNotEmpty;

            final visibleGroups = [
              for (final (status, items) in groups)
                if (filter == _Filter.all || filter == _filterFor(status))
                  (status, items.where(_matchesTenant).toList()),
            ];
            final visibleExpenses =
                filter == _Filter.all || filter == _Filter.expenses
                    ? expenses.where(_matchesExpense).toList()
                    : const <ExpenseModel>[];
            final nothingMatches = _query.isNotEmpty &&
                visibleGroups.every((g) => g.$2.isEmpty) &&
                visibleExpenses.isEmpty;

            return RefreshIndicator(
              onRefresh: () => refreshWorkspace(context),
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  _appBar(),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _monthSwitcher(state.month),
                          const SizedBox(height: 16),
                          _SummaryCard(summary: summary),
                          if (summary.tenants.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _StatusStrip(groups: groups),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (counts.values.where((c) => c > 0).length > 1 ||
                      showSearch)
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _FilterBarDelegate(
                        height: showSearch ? 112 : 60,
                        child: _filterBar(counts, filter, showSearch),
                      ),
                    ),
                  if (nothingMatches)
                    SliverToBoxAdapter(
                      child: PageEmpty(
                        icon: CupertinoIcons.search,
                        title: 'No matches',
                        message: 'Nothing this month matches "$_query".',
                      ),
                    ),
                  if (summary.tenants.isEmpty && state.monthExpenses.isEmpty)
                    const SliverToBoxAdapter(
                      child: PageEmpty(
                        icon: CupertinoIcons.doc_text,
                        title: 'Nothing for this month',
                        message:
                            'Rent and expenses for this month will show here.',
                      ),
                    ),
                  for (final (status, items) in visibleGroups)
                    if (items.isNotEmpty)
                      ..._tenantSection(status, items,
                          collapse: filter == _Filter.all && _query.isEmpty),
                  if (visibleExpenses.isNotEmpty)
                    ..._expenseSection(visibleExpenses,
                        collapse: filter == _Filter.all && _query.isEmpty),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _appBar() {
    final compact = MediaQuery.sizeOf(context).width < 380;
    return SliverAppBar(
      backgroundColor: AppTheme.backgroundColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      pinned: true,
      titleSpacing: 20,
      title: const Text(
        'Financials',
        style: TextStyle(
          color: AppTheme.textColor,
          fontWeight: FontWeight.bold,
          fontSize: 24,
        ),
      ),
      actions: [
        const NotificationBell(),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: compact
              ? IconButton.filledTonal(
                  tooltip: 'Add expense',
                  onPressed: () => showAddExpenseForm(context),
                  icon: const Icon(CupertinoIcons.plus, size: 18),
                )
              : FilledButton.tonalIcon(
                  onPressed: () => showAddExpenseForm(context),
                  icon: const Icon(CupertinoIcons.plus, size: 18),
                  label: const Text('Add expense'),
                ),
        ),
      ],
    );
  }

  /// ‹ November 2026 › — arrows step a month; the name opens a picker.
  Widget _monthSwitcher(String month) {
    return Row(
      children: [
        IconButton(
          tooltip: 'Previous month',
          onPressed: () => _shiftMonth(-1),
          icon: const Icon(CupertinoIcons.chevron_left, size: 20),
        ),
        Expanded(
          child: TextButton(
            onPressed: () => _pickMonth(month),
            style: TextButton.styleFrom(foregroundColor: AppTheme.textColor),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _formatMonth(month),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(width: 6),
                const Icon(CupertinoIcons.chevron_down,
                    size: 14, color: AppTheme.secondaryTextColor),
              ],
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next month',
          onPressed: _isCurrentMonth ? null : () => _shiftMonth(1),
          icon: const Icon(CupertinoIcons.chevron_right, size: 20),
        ),
      ],
    );
  }

  List<Widget> _sectionHeader(String title, int count, String total,
      {Color? color}) {
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 8),
          child: Row(
            children: [
              if (color != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: Text(
                  '$title · $count',
                  style: const TextStyle(
                    color: AppTheme.textColor,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Text(
                total,
                style: const TextStyle(
                  color: AppTheme.secondaryTextColor,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    ];
  }

  List<Widget> _tenantSection(
      PaymentStatus status, List<TenantPaymentStatus> items,
      {required bool collapse}) {
    final (color, title) = _statusStyle(status);
    final paid = status == PaymentStatus.paid;
    final total = items.fold<double>(
        0, (sum, t) => sum + (paid ? t.paidAmount : t.balance));
    final key = _filterFor(status);
    final shown = _shownCount(key, items.length, collapse);
    return [
      ..._sectionHeader(title, items.length, formatMoney(total), color: color),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: _Group(children: [
            for (final item in items.take(shown))
              _TenantRow(
                item: item,
                status: status,
                onTap: () => _tenantActions(item, status),
              ),
            if (collapse && items.length > _previewCount)
              _showMoreRow(key, items.length),
          ]),
        ),
      ),
    ];
  }

  List<Widget> _expenseSection(List<ExpenseModel> expenses,
      {required bool collapse}) {
    final total = expenses.fold<double>(0, (sum, e) => sum + e.amount);
    final shown = _shownCount(_Filter.expenses, expenses.length, collapse);
    return [
      ..._sectionHeader(
          'Expenses & refunds', expenses.length, '− ${formatMoney(total)}'),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: _Group(children: [
            for (final expense in expenses.take(shown))
              _ExpenseRow(
                expense: expense,
                onTap: () => context.push(
                    '/rooms/${Uri.encodeComponent(expense.roomId)}/expenses'),
              ),
            if (collapse && expenses.length > _previewCount)
              _showMoreRow(_Filter.expenses, expenses.length),
          ]),
        ),
      ),
    ];
  }

  int _shownCount(_Filter key, int length, bool collapse) =>
      !collapse || _expanded.contains(key)
          ? length
          : length.clamp(0, _previewCount);

  /// "Show all 12" / "Show less" at the foot of a long section.
  Widget _showMoreRow(_Filter key, int length) {
    final open = _expanded.contains(key);
    return InkWell(
      key: ValueKey('show-more-${key.name}'),
      onTap: () =>
          setState(() => open ? _expanded.remove(key) : _expanded.add(key)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              open ? 'Show less' : 'Show all $length',
              style: const TextStyle(
                color: AppTheme.primaryColor,
                fontWeight: FontWeight.w600,
                fontSize: 14,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              open ? CupertinoIcons.chevron_up : CupertinoIcons.chevron_down,
              size: 14,
              color: AppTheme.primaryColor,
            ),
          ],
        ),
      ),
    );
  }

  /// Chips to show one list at a time, plus search once the month is busy.
  Widget _filterBar(Map<_Filter, int> counts, _Filter filter, bool showSearch) {
    final chips = <(_Filter, String, Color?)>[
      (_Filter.all, 'All', null),
      for (final status in const [
        PaymentStatus.overdue,
        PaymentStatus.partial,
        PaymentStatus.upcoming,
        PaymentStatus.paid,
      ])
        (_filterFor(status), _statusStyle(status).$2, _statusStyle(status).$1),
      (_Filter.expenses, 'Expenses', AppTheme.secondaryTextColor),
    ];
    return Container(
      color: AppTheme.backgroundColor,
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: SizedBox(
                height: 44,
                child: TextField(
                  key: const ValueKey('financials-search'),
                  controller: _search,
                  onChanged: (v) => setState(() => _query = v.trim()),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search tenant, room or expense',
                    prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            icon: const Icon(CupertinoIcons.clear_circled_solid,
                                size: 18),
                            onPressed: () => setState(() {
                              _search.clear();
                              _query = '';
                            }),
                          ),
                    isDense: true,
                    filled: true,
                    fillColor: Colors.white,
                    contentPadding: EdgeInsets.zero,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: _border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: _border),
                    ),
                  ),
                ),
              ),
            ),
          SizedBox(
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              children: [
                for (final (key, label, color) in chips)
                  if (key == _Filter.all || (counts[key] ?? 0) > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: _FilterChip(
                        key: ValueKey('filter-${key.name}'),
                        label: label,
                        count: key == _Filter.all ? null : counts[key],
                        color: color,
                        selected: filter == key,
                        onTap: () => setState(() => _filter = key),
                      ),
                    ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 4),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: const TextStyle(
                      color: AppTheme.secondaryTextColor, fontSize: 13))),
          Text(value,
              style:
                  const TextStyle(fontSize: 13, fontWeight: FontWeight.w500)),
        ]),
      );

  /// Everything you can do for one tenant, in one place.
  void _tenantActions(TenantPaymentStatus item, PaymentStatus status) {
    final paid = status == PaymentStatus.paid;
    showModalBottomSheet(
      context: context,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.tenant.tenantName,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 4),
                    Text(
                      paid
                          ? 'Paid ${formatMoney(item.paidAmount)} for ${_formatMonth(_selectedMonth)}'
                          : '${formatMoney(item.balance)} left to pay for ${_formatMonth(_selectedMonth)}',
                      style:
                          const TextStyle(color: AppTheme.secondaryTextColor),
                    ),
                    const SizedBox(height: 12),
                    _fact(
                        'Moved in',
                        DateFormat('d MMM yyyy')
                            .format(item.tenant.joiningDate)),
                    _fact('Rent', formatMoney(item.tenant.rentAmount)),
                    if (item.tenant.monthlyDiscount > 0)
                      _fact('Monthly discount',
                          '− ${formatMoney(item.tenant.monthlyDiscount)}'),
                    if (item.discount > 0)
                      _fact('Discount this month',
                          '− ${formatMoney(item.discount)}'),
                    if (item.paidDate != null)
                      _fact('Last payment',
                          DateFormat('d MMM yyyy').format(item.paidDate!)),
                  ],
                ),
              ),
              if (!paid)
                ListTile(
                  leading: const Icon(CupertinoIcons.plus_circle,
                      color: AppTheme.primaryColor),
                  title: const Text('Record payment'),
                  onTap: () {
                    Navigator.pop(sheet);
                    _recordPayment(item);
                  },
                ),
              ListTile(
                leading: const Icon(CupertinoIcons.chat_bubble,
                    color: Color(0xff128c7e)),
                title: Text(paid ? 'Send WhatsApp message' : 'Send reminder'),
                onTap: () {
                  Navigator.pop(sheet);
                  openTenantWhatsApp(context, item.tenant,
                      month: _selectedMonth);
                },
              ),
              ListTile(
                leading: const Icon(CupertinoIcons.doc_text),
                title: const Text('Invoice & receipts'),
                onTap: () {
                  Navigator.pop(sheet);
                  openTenantSharing(context, item.tenant,
                      month: _selectedMonth);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _recordPayment(TenantPaymentStatus item) {
    final managementBloc = context.read<ManagementBloc>();
    final financialBloc = context.read<FinancialBloc>();
    final month = _selectedMonth;
    final due = item.balance;
    String amountText(double value) => value == value.roundToDouble()
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(2);
    final amount = TextEditingController(text: amountText(due));
    final discount = TextEditingController();
    // Follows "left to pay − discount" until the owner types an amount.
    var amountEdited = false;
    var paidOn = DateUtils.dateOnly(DateTime.now());
    var submitting = false;
    String? error;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      builder: (sheet) => StatefulBuilder(builder: (sheet, setSheet) {
        final received = parseMoney(amount.text) ?? 0;
        final off = parseMoney(discount.text) ?? 0;
        final left = due - received - off;
        final outcome = left > 0.005
            ? '${formatMoney(left)} will still be left to pay'
            : left < -0.005
                ? '${formatMoney(-left)} extra will be kept as credit'
                : 'This settles the month in full';
        return Padding(
          padding: EdgeInsets.fromLTRB(
              24, 0, 24, MediaQuery.of(sheet).viewInsets.bottom + 24),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Record payment',
                    style:
                        TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(
                    '${item.tenant.tenantName} · ${_formatMonth(month)} · '
                    '${formatMoney(due)} left to pay',
                    style: const TextStyle(color: AppTheme.secondaryTextColor)),
                const SizedBox(height: 20),
                TextField(
                  key: const ValueKey('payment-amount'),
                  controller: amount,
                  autofocus: true,
                  enabled: !submitting,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setSheet(() {
                    amountEdited = true;
                    error = null;
                  }),
                  decoration: InputDecoration(
                    labelText: 'Amount received',
                    prefixText: '${AppCurrency.code} ',
                    errorText: error,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('payment-discount'),
                  controller: discount,
                  enabled: !submitting,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  onChanged: (_) => setSheet(() {
                    error = null;
                    if (!amountEdited) {
                      final off = parseMoney(discount.text) ?? 0;
                      amount.text = amountText(
                          (due - off).clamp(0, double.infinity).toDouble());
                    }
                  }),
                  decoration: InputDecoration(
                    labelText: 'Discount (optional)',
                    prefixText: '${AppCurrency.code} ',
                    helperText: 'Rent you are letting go for this month',
                  ),
                ),
                const SizedBox(height: 16),
                QuickDateField(
                  label: 'Payment received on',
                  value: paidOn,
                  shortcuts: const {0: 'Today', -1: 'Yesterday'},
                  firstDate: DateTime(2020),
                  lastDate: DateTime.now(),
                  onChanged: (date) => setSheet(() => paidOn = date),
                ),
                const SizedBox(height: 16),
                Text(outcome,
                    key: const ValueKey('payment-outcome'),
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color:
                          left > 0.005 ? _partialColor : AppTheme.successColor,
                    )),
                const SizedBox(height: 16),
                FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: submitting
                      ? null
                      : () async {
                          final value = parseMoney(amount.text);
                          final waived = discount.text.trim().isEmpty
                              ? 0.0
                              : parseMoney(discount.text);
                          if (value == null || waived == null) {
                            setSheet(() => error = 'Enter a valid amount');
                            return;
                          }
                          if (value <= 0 && waived <= 0) {
                            setSheet(() => error =
                                'Enter the amount received or a discount');
                            return;
                          }
                          setSheet(() {
                            error = null;
                            submitting = true;
                          });
                          managementBloc.add(AddPayment(PaymentModel(
                            tenantId: item.tenant.tenantId!,
                            amount: value,
                            discount: waived,
                            paymentMonth: month,
                            paidDate: paidOn,
                          )));
                          await Future.delayed(
                              const Duration(milliseconds: 500));
                          if (!sheet.mounted) return;
                          Navigator.pop(sheet);
                          financialBloc
                              .add(FinancialLoadRequested(month: month));
                        },
                  child: submitting
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                              color: Colors.white, strokeWidth: 2),
                        )
                      : const Text('Save payment'),
                ),
              ],
            ),
          ),
        );
      }),
    );
  }

  Future<void> _pickMonth(String currentMonth) async {
    final current = _monthDate(currentMonth);
    final now = DateTime.now();
    var year = current.year;

    await showModalBottomSheet(
      context: context,
      showDragHandle: true,
      useRootNavigator: true,
      backgroundColor: Colors.white,
      builder: (sheet) => StatefulBuilder(
        builder: (sheet, setSheet) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Previous year',
                      icon: const Icon(CupertinoIcons.chevron_left, size: 20),
                      onPressed: () => setSheet(() => year--),
                    ),
                    Expanded(
                      child: Text('$year',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              fontSize: 18, fontWeight: FontWeight.w600)),
                    ),
                    IconButton(
                      tooltip: 'Next year',
                      icon: const Icon(CupertinoIcons.chevron_right, size: 20),
                      onPressed: year >= now.year
                          ? null
                          : () => setSheet(() => year++),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                GridView.count(
                  crossAxisCount: 4,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.6,
                  children: [
                    for (var m = 1; m <= 12; m++)
                      _MonthCell(
                        label: DateFormat('MMM').format(DateTime(2000, m)),
                        selected: year == current.year && m == current.month,
                        enabled: year < now.year ||
                            (year == now.year && m <= now.month),
                        onTap: () {
                          Navigator.pop(sheet);
                          _load(_monthKey(DateTime(year, m)));
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The month at a glance: rent collected against rent due, then how the
/// money that came in becomes profit.
class _SummaryCard extends StatelessWidget {
  final MonthFinancials summary;
  const _SummaryCard({required this.summary});

  @override
  Widget build(BuildContext context) {
    final percent = (summary.progress * 100).round();
    const muted = TextStyle(color: AppTheme.secondaryTextColor, fontSize: 13);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Rent collected', style: muted),
          const SizedBox(height: 4),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.end,
            spacing: 8,
            children: [
              Text(
                formatMoney(summary.collected),
                key: const ValueKey('financials-collected'),
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.textColor,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 5),
                child: Text('of ${formatMoney(summary.expected)} due',
                    key: const ValueKey('financials-expected'), style: muted),
              ),
            ],
          ),
          if (summary.discounts > 0)
            Text('After ${formatMoney(summary.discounts)} in discounts',
                key: const ValueKey('financials-discounts'), style: muted),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: summary.progress,
              minHeight: 8,
              backgroundColor: const Color(0xFFF2F2F2),
              valueColor:
                  const AlwaysStoppedAnimation<Color>(AppTheme.successColor),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('$percent% collected', style: muted),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(
                summary.outstanding > 0
                    ? '${formatMoney(summary.outstanding)} still to collect'
                    : 'All collected',
                key: const ValueKey('financials-outstanding'),
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: summary.outstanding > 0
                      ? AppTheme.errorColor
                      : AppTheme.successColor,
                ),
              )),
            ],
          ),
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Divider(height: 1, color: _border),
          ),
          _line('Money in', formatMoney(summary.collected)),
          _line('Expenses', '− ${formatMoney(summary.expenses)}'),
          _line('Refunds', '− ${formatMoney(summary.refunds)}'),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(
                child: Text('Net profit',
                    style:
                        TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
              Text(
                formatMoney(summary.profit),
                key: const ValueKey('financials-profit'),
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: summary.profit < 0
                      ? AppTheme.errorColor
                      : AppTheme.textColor,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Row(
          children: [
            Expanded(
              child: Text(label,
                  style: const TextStyle(color: AppTheme.secondaryTextColor)),
            ),
            Text(value,
                style: const TextStyle(
                    color: AppTheme.textColor, fontWeight: FontWeight.w500)),
          ],
        ),
      );
}

/// One stacked bar showing how many tenants are in each status. The filter
/// chips below it carry the labels and counts.
class _StatusStrip extends StatelessWidget {
  final List<(PaymentStatus, List<TenantPaymentStatus>)> groups;
  const _StatusStrip({required this.groups});

  @override
  Widget build(BuildContext context) {
    final shown = [
      for (final (status, items) in groups)
        if (items.isNotEmpty) (status, items.length),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 6,
            child: Row(
              children: [
                for (final (status, count) in shown)
                  Expanded(
                    flex: count,
                    child: Container(
                      margin: const EdgeInsets.only(right: 2),
                      color: _statusStyle(status).$1,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Keeps the filter chips (and search) stuck under the app bar while the
/// lists scroll.
class _FilterBarDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;
  _FilterBarDelegate({required this.height, required this.child});

  @override
  double get minExtent => height;
  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) =>
      SizedBox.expand(child: child);

  // Rebuilt each frame by the parent, so always repaint with fresh state.
  @override
  bool shouldRebuild(_FilterBarDelegate old) => true;
}

class _FilterChip extends StatelessWidget {
  final String label;
  final int? count;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;
  const _FilterChip({
    super.key,
    required this.label,
    required this.count,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : AppTheme.textColor;
    return Material(
      color: selected ? AppTheme.textColor : Colors.white,
      shape: StadiumBorder(
        side: BorderSide(color: selected ? AppTheme.textColor : _border),
      ),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (color != null) ...[
                Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle),
                ),
                const SizedBox(width: 6),
              ],
              Text(label,
                  style: TextStyle(
                      color: fg, fontSize: 13, fontWeight: FontWeight.w600)),
              if (count != null) ...[
                const SizedBox(width: 6),
                Text('$count',
                    style: TextStyle(
                        color: selected
                            ? Colors.white70
                            : AppTheme.secondaryTextColor,
                        fontSize: 13,
                        fontWeight: FontWeight.w500)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Rows in one bordered block, separated by hairlines.
class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              const Divider(
                  height: 1, indent: 16, endIndent: 16, color: _border),
            children[i],
          ],
        ],
      ),
    );
  }
}

class _TenantRow extends StatelessWidget {
  final TenantPaymentStatus item;
  final PaymentStatus status;
  final VoidCallback onTap;
  const _TenantRow(
      {required this.item, required this.status, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final (color, _) = _statusStyle(status);
    final day = DateFormat('d MMM');
    final late = item.isLate(DateTime.now());
    final paid = status == PaymentStatus.paid;

    final (String amount, String statusNote) = switch (status) {
      PaymentStatus.paid => (
          formatMoney(item.paidAmount),
          item.credit > 0 ? '${formatMoney(item.credit)} extra' : 'Paid in full'
        ),
      PaymentStatus.partial => (
          formatMoney(item.balance),
          'Paid ${formatMoney(item.paidAmount)} of ${formatMoney(item.rentAmount)}'
        ),
      PaymentStatus.overdue => (
          formatMoney(item.balance),
          'Overdue since ${day.format(item.dueDate)}'
        ),
      PaymentStatus.upcoming => (
          formatMoney(item.balance),
          'Due ${day.format(item.dueDate)}'
        ),
    };
    final note = item.discount > 0
        ? '$statusNote · ${formatMoney(item.discount)} off'
        : statusNote;
    final noteColor = status == PaymentStatus.partial && late
        ? AppTheme.errorColor
        : status == PaymentStatus.upcoming
            ? AppTheme.secondaryTextColor
            : color;

    final place = [
      item.roomNumber ?? 'Room ${item.tenant.roomId}',
      if (item.buildingName != null) item.buildingName!,
    ].join(' · ');

    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.tenant.active
                        ? item.tenant.tenantName
                        : '${item.tenant.tenantName} (checked out)',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 15,
                      color: AppTheme.textColor,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(place,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.secondaryTextColor, fontSize: 13)),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    amount,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: paid
                          ? AppTheme.textColor
                          : color == AppTheme.secondaryTextColor
                              ? AppTheme.textColor
                              : color,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(note,
                      textAlign: TextAlign.end,
                      style: TextStyle(
                          color: noteColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w500)),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(CupertinoIcons.chevron_right,
                size: 14, color: AppTheme.secondaryTextColor),
          ],
        ),
      ),
    );
  }
}

class _ExpenseRow extends StatelessWidget {
  final ExpenseModel expense;
  final VoidCallback onTap;
  const _ExpenseRow({required this.expense, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final refund = expense.expenseType == ExpenseType.refund;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(expense.displayName,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                          color: AppTheme.textColor)),
                  const SizedBox(height: 2),
                  Text(
                    '${refund ? 'Refund' : expense.categoryName} · ${DateFormat('d MMM').format(expense.date)}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.secondaryTextColor, fontSize: 13),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            Text('− ${formatMoney(expense.amount)}',
                style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: AppTheme.textColor)),
            const SizedBox(width: 4),
            const Icon(CupertinoIcons.chevron_right,
                size: 14, color: AppTheme.secondaryTextColor),
          ],
        ),
      ),
    );
  }
}

class _MonthCell extends StatelessWidget {
  final String label;
  final bool selected, enabled;
  final VoidCallback onTap;
  const _MonthCell(
      {required this.label,
      required this.selected,
      required this.enabled,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? AppTheme.textColor : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: selected ? AppTheme.textColor : _border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: enabled ? onTap : null,
        child: Center(
          child: Text(
            label,
            style: TextStyle(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
              color: selected
                  ? Colors.white
                  : enabled
                      ? AppTheme.textColor
                      : const Color(0xFFBDBDBD),
            ),
          ),
        ),
      ),
    );
  }
}
