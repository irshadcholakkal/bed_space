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

  @override
  void initState() {
    super.initState();
    // Load on entry so another month's data is never shown.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _load(_selectedMonth);
    });
  }

  void _load(String month) {
    setState(() => _selectedMonth = month);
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
                (status, summary.withStatus(status)),
            ];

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
                  if (summary.tenants.isEmpty && state.monthExpenses.isEmpty)
                    const SliverToBoxAdapter(
                      child: PageEmpty(
                        icon: CupertinoIcons.doc_text,
                        title: 'Nothing for this month',
                        message:
                            'Rent and expenses for this month will show here.',
                      ),
                    ),
                  for (final (status, items) in groups)
                    if (items.isNotEmpty) ..._tenantSection(status, items),
                  if (state.monthExpenses.isNotEmpty)
                    ..._expenseSection(state.monthExpenses),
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
      PaymentStatus status, List<TenantPaymentStatus> items) {
    final (color, title) = _statusStyle(status);
    final paid = status == PaymentStatus.paid;
    final total = items.fold<double>(
        0, (sum, t) => sum + (paid ? t.paidAmount : t.balance));
    return [
      ..._sectionHeader(title, items.length, formatMoney(total), color: color),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: _Group(children: [
            for (final item in items)
              _TenantRow(
                item: item,
                status: status,
                onTap: () => _tenantActions(item, status),
              ),
          ]),
        ),
      ),
    ];
  }

  List<Widget> _expenseSection(List<ExpenseModel> expenses) {
    final total = expenses.fold<double>(0, (sum, e) => sum + e.amount);
    return [
      ..._sectionHeader(
          'Expenses & refunds', expenses.length, '− ${formatMoney(total)}'),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        sliver: SliverToBoxAdapter(
          child: _Group(children: [
            for (final expense in expenses)
              _ExpenseRow(
                expense: expense,
                onTap: () => context.push(
                    '/rooms/${Uri.encodeComponent(expense.roomId)}/expenses'),
              ),
          ]),
        ),
      ),
    ];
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
                    prefixText: 'AED ',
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
                  decoration: const InputDecoration(
                    labelText: 'Discount (optional)',
                    prefixText: 'AED ',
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

/// One stacked bar showing how many tenants are in each status.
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
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            for (final (status, count) in shown)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                        color: _statusStyle(status).$1, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                  Text('$count ${_statusStyle(status).$2.toLowerCase()}',
                      style: const TextStyle(
                          fontSize: 12, color: AppTheme.secondaryTextColor)),
                ],
              ),
          ],
        ),
      ],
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
