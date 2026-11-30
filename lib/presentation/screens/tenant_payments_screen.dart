import 'package:flutter/cupertino.dart';
import 'package:go_router/go_router.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/financial/financial_bloc.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/expense_model.dart';
import '../theme/app_theme.dart';
import '../widgets/add_expense_form.dart';
import '../widgets/form_sheet.dart' show formatMoney, parseMoney;
import '../widgets/sharing_actions.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/page_status.dart';
import '../widgets/reminders.dart';

class TenantPaymentsScreen extends StatefulWidget {
  const TenantPaymentsScreen({super.key});

  @override
  State<TenantPaymentsScreen> createState() => _TenantPaymentsScreenState();
}

class _TenantPaymentsScreenState extends State<TenantPaymentsScreen> {
  late String _selectedMonth;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    // Trigger load on entry to avoid stale data from other months
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        context
            .read<FinancialBloc>()
            .add(FinancialLoadRequested(month: _selectedMonth));
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      body: SafeArea(
        child: BlocBuilder<FinancialBloc, FinancialState>(
          builder: (context, state) {
            if (state is FinancialInitial) {
              return const SkeletonDashboard();
            }

            if (state is FinancialLoading) {
              return const SkeletonDashboard();
            }

            if (state is FinancialLoaded) {
              final summary = state.summary;
              final paidTenants = summary.withStatus(PaymentStatus.paid);
              final partialTenants = summary.withStatus(PaymentStatus.partial);
              final overdueTenants = summary.withStatus(PaymentStatus.overdue);
              final upcomingTenants =
                  summary.withStatus(PaymentStatus.upcoming);

              return RefreshIndicator(
                onRefresh: () => refreshWorkspace(context),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    _buildSliverAppBar(),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildMonthSelector(state.month),
                            const SizedBox(height: 24),
                            _buildRevenueSummary(summary),
                            const SizedBox(height: 32),
                            _buildChartsSection(
                              paidTenants,
                              partialTenants,
                              overdueTenants,
                              upcomingTenants,
                            ),
                            const SizedBox(height: 32),
                            if (summary.tenants.isEmpty)
                              const Center(
                                child: Text("No data for this month"),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (overdueTenants.isNotEmpty)
                      _buildTenantSection(
                        'Overdue',
                        overdueTenants,
                        PaymentStatus.overdue,
                      ),
                    if (partialTenants.isNotEmpty)
                      _buildTenantSection(
                        'Partially paid',
                        partialTenants,
                        PaymentStatus.partial,
                      ),
                    if (upcomingTenants.isNotEmpty)
                      _buildTenantSection(
                        'Not due yet',
                        upcomingTenants,
                        PaymentStatus.upcoming,
                      ),
                    if (paidTenants.isNotEmpty)
                      _buildTenantSection(
                        'Paid',
                        paidTenants,
                        PaymentStatus.paid,
                      ),
                    if (state.monthExpenses.isNotEmpty)
                      _buildExpensesSection(state.monthExpenses),
                    const SliverPadding(padding: EdgeInsets.only(bottom: 100)),
                  ],
                ),
              );
            }
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  }

  SliverAppBar _buildSliverAppBar() {
    return SliverAppBar(
      backgroundColor: AppTheme.backgroundColor,
      elevation: 0,
      expandedHeight: 120,
      floating: false,
      pinned: true,
      flexibleSpace: FlexibleSpaceBar(
        centerTitle: false,
        titlePadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        title: Text(
          'Financials',
          style: TextStyle(
            color: AppTheme.textColor,
            fontWeight: FontWeight.bold,
            fontSize: 24, // Explicit size for consistency
          ),
        ),
      ),
      actions: [
        const NotificationBell(),
        Padding(
          padding: const EdgeInsets.only(right: 12),
          // Small phones: icon only, so the title keeps its room.
          child: MediaQuery.sizeOf(context).width < 380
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

  Widget _buildMonthSelector(String currentMonth) {
    return GestureDetector(
      onTap: () => _selectMonth(currentMonth),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.05),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              CupertinoIcons.calendar,
              color: AppTheme.primaryColor,
              size: 20,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                _formatMonth(currentMonth),
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                  color: AppTheme.textColor,
                ),
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              CupertinoIcons.chevron_down,
              color: AppTheme.secondaryTextColor,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRevenueSummary(MonthFinancials summary) {
    const label = TextStyle(color: Colors.white70, fontSize: 14);
    const value = TextStyle(
        color: Colors.white, fontSize: 26, fontWeight: FontWeight.bold);
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppTheme.primaryColor,
            AppTheme.primaryColor.withValues(alpha: 0.8),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: AppTheme.primaryColor.withValues(alpha: 0.3),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Collected', style: label),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(formatMoney(summary.collected),
                          key: const ValueKey('financials-collected'),
                          style: value),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Text('Net profit', style: label),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Text(formatMoney(summary.profit),
                          key: const ValueKey('financials-profit'),
                          style: value),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _buildSummaryChip('Rent due', formatMoney(summary.expected)),
              _buildSummaryChip(
                  'Outstanding', formatMoney(summary.outstanding)),
              _buildSummaryChip('Expenses', formatMoney(summary.expenses)),
              _buildSummaryChip('Refunds', formatMoney(summary.refunds)),
            ],
          ),
          const SizedBox(height: 16),
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: LinearProgressIndicator(
              value: summary.progress,
              backgroundColor: Colors.white.withValues(alpha: 0.2),
              valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
              minHeight: 6,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${(summary.progress * 100).round()}% of this month\'s rent collected',
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryChip(String label, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text.rich(
        TextSpan(children: [
          TextSpan(
            text: '$label: ',
            style: const TextStyle(color: Colors.white70, fontSize: 12),
          ),
          TextSpan(
            text: value,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          ),
        ]),
      ),
    );
  }

  Widget _buildChartsSection(
      List paid, List partial, List overdue, List upcoming) {
    if (paid.isEmpty &&
        partial.isEmpty &&
        overdue.isEmpty &&
        upcoming.isEmpty) {
      return const SizedBox.shrink();
    }
    final groups = [
      (AppTheme.successColor, 'Paid', paid.length),
      (Colors.orange, 'Partially paid', partial.length),
      (AppTheme.errorColor, 'Overdue', overdue.length),
      (AppTheme.secondaryTextColor, 'Not due yet', upcoming.length),
    ];

    return SizedBox(
      height: 200,
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: PieChart(
              PieChartData(
                sectionsSpace: 0,
                centerSpaceRadius: 40,
                sections: [
                  for (final (color, _, count) in groups)
                    if (count > 0)
                      PieChartSectionData(
                        color: color,
                        value: count.toDouble(),
                        title: '',
                        radius: 24,
                      ),
                ],
              ),
            ),
          ),
          Expanded(
            flex: 6,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (final (color, name, count) in groups) ...[
                  _buildLegendItem(color, name, '$count'),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendItem(Color color, String label, String value) {
    return Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: AppTheme.secondaryTextColor,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          value,
          style: TextStyle(
            color: AppTheme.textColor,
            fontWeight: FontWeight.bold,
            fontSize: 16,
          ),
        ),
      ],
    );
  }

  SliverList _buildTenantSection(
    String title,
    List<TenantPaymentStatus> items,
    PaymentStatus status,
  ) {
    final (Color statusColor, IconData statusIcon) = switch (status) {
      PaymentStatus.paid => (AppTheme.successColor, CupertinoIcons.checkmark),
      PaymentStatus.partial => (Colors.orange, CupertinoIcons.clock_fill),
      PaymentStatus.overdue => (
          AppTheme.errorColor,
          CupertinoIcons.exclamationmark
        ),
      PaymentStatus.upcoming => (
          AppTheme.secondaryTextColor,
          CupertinoIcons.calendar
        ),
    };
    final now = DateTime.now();
    final day = DateFormat('d MMM');
    final total = items.fold<double>(
        0,
        (sum, t) =>
            sum + (status == PaymentStatus.paid ? t.paidAmount : t.balance));

    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Text(
              '${title.toUpperCase()} · ${items.length} · ${formatMoney(total)}',
              style: TextStyle(
                color: AppTheme.secondaryTextColor,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
          );
        }
        final item = items[index - 1];
        final late = item.isLate(now);

        // What the card says about the money, per status.
        final (String amount, String note, Color noteColor) = switch (status) {
          PaymentStatus.paid => (
              formatMoney(item.paidAmount),
              item.credit > 0
                  ? '${formatMoney(item.credit)} extra'
                  : 'Paid in full',
              AppTheme.successColor
            ),
          PaymentStatus.partial => (
              formatMoney(item.balance),
              late
                  ? 'Left to pay · overdue since ${day.format(item.dueDate)}'
                  : 'Left to pay · due ${day.format(item.dueDate)}',
              late ? AppTheme.errorColor : Colors.orange
            ),
          PaymentStatus.overdue => (
              formatMoney(item.balance),
              'Overdue since ${day.format(item.dueDate)}',
              AppTheme.errorColor
            ),
          PaymentStatus.upcoming => (
              formatMoney(item.balance),
              'Due ${day.format(item.dueDate)}',
              AppTheme.secondaryTextColor
            ),
        };

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.1)),
            ),
            child: InkWell(
              onTap: status == PaymentStatus.paid
                  ? null // No action if already fully paid
                  : () => _showAddPaymentDialog(
                        context,
                        item.tenant.tenantId!,
                        item.tenant.tenantName,
                        _selectedMonth,
                        item.balance,
                      ),
              borderRadius: BorderRadius.circular(16),
              child: ListTile(
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                leading: CircleAvatar(
                  backgroundColor: statusColor.withValues(alpha: 0.1),
                  child: Icon(statusIcon, color: statusColor, size: 18),
                ),
                title: Text(
                  '${item.tenant.tenantName}${!item.tenant.active ? " (Checked Out)" : ""}',
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textColor,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${item.buildingName ?? "Unknown"} · ${item.roomNumber ?? 'Room ${item.tenant.roomId}'}',
                      style: const TextStyle(
                        color: AppTheme.secondaryTextColor,
                        fontSize: 13,
                      ),
                    ),
                    if (status != PaymentStatus.paid)
                      Text(
                        'Paid ${formatMoney(item.paidAmount)} of ${formatMoney(item.rentAmount)}',
                        style: const TextStyle(
                          color: AppTheme.secondaryTextColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    if (note.isNotEmpty)
                      Text(
                        note,
                        style: TextStyle(
                          color: noteColor,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    TextButton.icon(
                      icon: const Icon(CupertinoIcons.chat_bubble, size: 16),
                      label: const Text('WhatsApp'),
                      style: TextButton.styleFrom(
                          foregroundColor: const Color(0xff128c7e)),
                      onPressed: () => openTenantWhatsApp(context, item.tenant,
                          month: _selectedMonth),
                    ),
                  ],
                ),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        amount,
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: status == PaymentStatus.paid
                              ? AppTheme.textColor
                              : statusColor == AppTheme.secondaryTextColor
                                  ? AppTheme.textColor
                                  : statusColor,
                        ),
                      ),
                      if (status != PaymentStatus.paid)
                        const Text(
                          'Tap to record',
                          style: TextStyle(
                            color: AppTheme.primaryColor,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                  IconButton(
                      tooltip: 'WhatsApp, invoice & receipts',
                      icon: const Icon(CupertinoIcons.square_arrow_up),
                      onPressed: () => openTenantSharing(context, item.tenant,
                          month: _selectedMonth)),
                ]),
              ),
            ),
          ),
        );
      }, childCount: items.length + 1),
    );
  }

  SliverList _buildExpensesSection(List<ExpenseModel> expenses) {
    return SliverList(
      delegate: SliverChildBuilderDelegate((context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
            child: Text(
              'EXPENSES & REFUNDS',
              style: TextStyle(
                color: AppTheme.secondaryTextColor,
                fontSize: 12,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
              ),
            ),
          );
        }
        final expense = expenses[index - 1];
        final isRefund = expense.expenseType == ExpenseType.refund;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.grey.withValues(alpha: 0.1)),
            ),
            child: ListTile(
              onTap: () => context.push(
                  '/rooms/${Uri.encodeComponent(expense.roomId)}/expenses'),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 8,
              ),
              leading: CircleAvatar(
                backgroundColor:
                    (isRefund ? AppTheme.warningColor : AppTheme.errorColor)
                        .withValues(alpha: 0.1),
                child: Icon(
                  isRefund
                      ? CupertinoIcons.arrow_uturn_left
                      : CupertinoIcons.money_dollar_circle,
                  color: isRefund ? AppTheme.warningColor : AppTheme.errorColor,
                  size: 18,
                ),
              ),
              title: Text(
                expense.displayName,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textColor,
                ),
              ),
              subtitle: Text(
                '${expense.categoryName} · ${DateFormat('dd MMM yyyy').format(expense.date)}',
                style: const TextStyle(
                  color: AppTheme.secondaryTextColor,
                  fontSize: 13,
                ),
              ),
              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(
                  'AED ${expense.amount.toStringAsFixed(2)}',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color:
                        isRefund ? AppTheme.warningColor : AppTheme.errorColor,
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(CupertinoIcons.chevron_right,
                    size: 16, color: AppTheme.secondaryTextColor),
              ]),
            ),
          ),
        );
      }, childCount: expenses.length + 1),
    );
  }

  void _showAddPaymentDialog(
    BuildContext context,
    String tenantId,
    String tenantName,
    String month,
    double dueAmount,
  ) {
    final managementBloc = context.read<ManagementBloc>();
    final amountController = TextEditingController(
      text: dueAmount == dueAmount.roundToDouble()
          ? dueAmount.toStringAsFixed(0)
          : dueAmount.toStringAsFixed(2),
    );
    DateTime selectedDate = DateTime.now();

    bool isSubmitting = false;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Container(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(context).viewInsets.bottom,
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    Text(
                      'Add Payment',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Recording payment for $tenantName',
                      style:
                          const TextStyle(color: AppTheme.secondaryTextColor),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: amountController,
                      decoration: const InputDecoration(
                        labelText: 'Payment Amount',
                        prefixIcon: Icon(CupertinoIcons.money_dollar_circle),
                      ),
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      enabled: !isSubmitting,
                    ),
                    const SizedBox(height: 16),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: AppTheme.primaryColor.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            CupertinoIcons.calendar,
                            color: AppTheme.primaryColor,
                          ),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Payment Month',
                                style: TextStyle(
                                  color: AppTheme.secondaryTextColor,
                                  fontSize: 12,
                                ),
                              ),
                              Text(
                                _formatMonth(month),
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.textColor,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 32),
                    ElevatedButton(
                      onPressed: isSubmitting
                          ? null
                          : () async {
                              final amount = parseMoney(amountController.text);
                              if (amount == null || amount <= 0) return;

                              setState(() {
                                isSubmitting = true;
                              });

                              final payment = PaymentModel(
                                tenantId: tenantId,
                                amount: amount,
                                paymentMonth: month,
                                paidDate: selectedDate,
                              );

                              managementBloc.add(AddPayment(payment));

                              await Future.delayed(
                                  const Duration(milliseconds: 500));

                              if (context.mounted) {
                                Navigator.pop(context);
                                context.read<FinancialBloc>().add(
                                      FinancialLoadRequested(
                                          month: _selectedMonth),
                                    );
                              }
                            },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: isSubmitting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Text('Confirm Payment'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed:
                          isSubmitting ? null : () => Navigator.pop(context),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: const Text('Cancel'),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _formatMonth(String month) {
    try {
      final parts = month.split('-');
      final year = int.parse(parts[0]);
      final monthNum = int.parse(parts[1]);
      final date = DateTime(year, monthNum);
      return DateFormat('MMMM yyyy').format(date);
    } catch (e) {
      return month;
    }
  }

  Future<void> _selectMonth(String currentMonth) async {
    final financialBloc = context.read<FinancialBloc>();
    final parts = currentMonth.split('-');
    int selectedYear = int.parse(parts[0]);
    int selectedMonth = int.parse(parts[1]);

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (sheetContext) => BlocProvider.value(
        value: financialBloc,
        child: StatefulBuilder(
          builder: (stateContext, setModalState) {
            return Container(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 24),
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Text(
                    'Select Month',
                    style:
                        Theme.of(stateContext).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: AppTheme.textColor,
                            ),
                  ),
                  const SizedBox(height: 24),
                  // Year Selector
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryColor.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          icon: const Icon(CupertinoIcons.chevron_left,
                              color: AppTheme.primaryColor),
                          onPressed: () => setModalState(() => selectedYear--),
                        ),
                        Text(
                          '$selectedYear',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryColor,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(CupertinoIcons.chevron_right,
                              color: AppTheme.primaryColor),
                          onPressed: () => setModalState(() => selectedYear++),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 24),
                  // Month Grid
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 16,
                      crossAxisSpacing: 16,
                      childAspectRatio: 1.8,
                    ),
                    itemCount: 12,
                    itemBuilder: (gridContext, index) {
                      final monthIndex = index + 1;
                      final isSelected = selectedMonth == monthIndex;
                      final monthName =
                          DateFormat('MMMM').format(DateTime(2022, monthIndex));

                      // Check if the month is in the future
                      final now = DateTime.now();
                      final isFuture = selectedYear > now.year ||
                          (selectedYear == now.year && monthIndex > now.month);

                      return InkWell(
                        onTap: isFuture
                            ? null
                            : () async {
                                setModalState(() => selectedMonth = monthIndex);
                                final newMonthStr =
                                    '$selectedYear-${monthIndex.toString().padLeft(2, '0')}';

                                setState(() {
                                  _selectedMonth = newMonthStr;
                                });

                                // Use the captured bloc directly
                                financialBloc.add(
                                    FinancialLoadRequested(month: newMonthStr));
                                await Future.delayed(
                                    const Duration(milliseconds: 500));
                                if (!sheetContext.mounted) return;
                                Navigator.pop(sheetContext);
                              },
                        borderRadius: BorderRadius.circular(16),
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? AppTheme.primaryColor
                                : isFuture
                                    ? Colors.grey.shade50
                                    : Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isSelected
                                  ? AppTheme.primaryColor
                                  : isFuture
                                      ? Colors.grey.shade100
                                      : Colors.grey.shade200,
                              width: 1.5,
                            ),
                            boxShadow: (isSelected && !isFuture)
                                ? [
                                    BoxShadow(
                                      color: AppTheme.primaryColor
                                          .withValues(alpha: 0.3),
                                      blurRadius: 8,
                                      offset: const Offset(0, 4),
                                    )
                                  ]
                                : null,
                          ),
                          child: Text(
                            monthName,
                            style: TextStyle(
                              color: isSelected
                                  ? Colors.white
                                  : isFuture
                                      ? Colors.grey.shade400
                                      : AppTheme.textColor,
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.w500,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
