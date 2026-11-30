/// Per-tenant rent balance, payment history and payment entry.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/tenant_model.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/expense_model.dart';
import '../theme/app_theme.dart';
import '../widgets/sharing_actions.dart';
import '../../data/models/billing_snapshot.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/page_status.dart';
import '../widgets/form_sheet.dart' show parseMoney;

class RentBalanceScreen extends StatefulWidget {
  final String tenantId;

  const RentBalanceScreen({super.key, required this.tenantId});

  @override
  State<RentBalanceScreen> createState() => _RentBalanceScreenState();
}

class _RentBalanceScreenState extends State<RentBalanceScreen> {
  @override
  initState() {
    super.initState();
    // Load tenant balance when screen initializes
    context.read<ManagementBloc>().add(LoadTenantBalance(widget.tenantId));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: Text(
          'Rent Balance',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                color: AppTheme.textColor,
                fontWeight: FontWeight.bold,
              ),
        ),
        backgroundColor: AppTheme.backgroundColor,
        elevation: 0,
        centerTitle: false,
        actions: [
          IconButton(
            icon: const Icon(
              CupertinoIcons.plus_circle,
              color: AppTheme.primaryColor,
            ),
            tooltip: 'Add Payment',
            onPressed: () => _showAddPaymentDialog(context),
          ),
        ],
      ),
      body: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          if (state is ManagementInitial) {
            context.read<ManagementBloc>().add(
                  LoadTenantBalance(widget.tenantId),
                );
            return const SkeletonDetail();
          }

          if (state is ManagementLoaded) {
            // If we are loading specifically for this screen, show indicator?
            // Logic is tricky because ManagementLoaded is shared.
            // We can check if tenantBalance matches our ID or just show what we have.

            final balance = state.tenantBalance;
            if (balance.isEmpty && state.isLoading) {
              return const SkeletonDetail();
            }

            // If we have data, show it.
            if (balance.isNotEmpty) {
              final totalDue = balance['totalDue'] as double? ?? 0.0;
              final totalPaid = balance['totalPaid'] as double? ?? 0.0;
              final rentBalance = balance['balance'] as double? ?? 0.0;
              // Check if payments is List<PaymentModel> or List<dynamic>
              final payments =
                  (balance['payments'] as List?)?.cast<PaymentModel>() ?? [];

              final tenant = balance['tenant'] as TenantModel?;
              final totalRefunded = balance['totalRefunded'] as double? ?? 0.0;
              final expenses =
                  (balance['expenses'] as List?)?.cast<ExpenseModel>() ?? [];
              final stayDays = balance['stayDays'] as int? ?? 0;

              if (tenant == null) {
                return const Center(child: Text('Tenant details not found'));
              }

              return RefreshIndicator(
                color: AppTheme.primaryColor,
                onRefresh: () async {
                  if (!await refreshWorkspace(context) || !context.mounted) {
                    return;
                  }
                  context.read<ManagementBloc>().add(
                        LoadTenantBalance(widget.tenantId),
                      );
                },
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: EdgeInsets.zero, // Padding moved to internal column
                  child: Column(
                    children: [
                      if (state.isLoading)
                        const LinearProgressIndicator(
                          color: AppTheme.primaryColor,
                          backgroundColor: Colors.transparent,
                          minHeight: 2,
                        ),
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Balance Summary
                            Container(
                              padding: const EdgeInsets.all(24),
                              decoration: AppTheme.cardDecoration,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        backgroundColor: AppTheme.primaryColor
                                            .withValues(alpha: 0.1),
                                        child: Text(
                                          tenant.tenantName[0].toUpperCase(),
                                          style: const TextStyle(
                                            color: AppTheme.primaryColor,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              tenant.tenantName,
                                              style: const TextStyle(
                                                fontSize: 20,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.textColor,
                                              ),
                                            ),
                                            if (!tenant.active)
                                              Container(
                                                margin: const EdgeInsets.only(
                                                  top: 4,
                                                ),
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 2,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: AppTheme.errorColor
                                                      .withValues(alpha: 0.1),
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                ),
                                                child: const Text(
                                                  'CHECKED OUT',
                                                  style: TextStyle(
                                                    color: AppTheme.errorColor,
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 24),
                                  _buildBalanceRow(
                                    'Total Due',
                                    'د.إ${totalDue.toStringAsFixed(0)}',
                                    AppTheme.textColor,
                                  ),
                                  _buildBalanceRow(
                                    'Total Paid',
                                    'د.إ${totalPaid.toStringAsFixed(0)}',
                                    AppTheme.successColor,
                                  ),
                                  if (totalRefunded > 0)
                                    _buildBalanceRow(
                                      'Amount Returned',
                                      'د.إ${totalRefunded.toStringAsFixed(0)}',
                                      AppTheme.warningColor,
                                    ),
                                  Divider(
                                    height: 32,
                                    color: Colors.grey.withValues(alpha: 0.1),
                                  ),
                                  _buildBalanceRow(
                                    rentBalance > 1
                                        ? 'Net Amount Owed'
                                        : rentBalance < -1
                                            ? 'Net Credit'
                                            : 'Settle Clean',
                                    'د.إ${rentBalance.abs().toStringAsFixed(0)}',
                                    rentBalance > 1
                                        ? AppTheme.errorColor
                                        : rentBalance < -1
                                            ? AppTheme.successColor
                                            : AppTheme.textColor,
                                    isBold: true,
                                  ),
                                  if (rentBalance > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        'Outstanding (Overdue)',
                                        style: TextStyle(
                                          color: AppTheme.errorColor
                                              .withValues(alpha: 0.8),
                                          fontSize: 12,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ),
                                  if (rentBalance < 0)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8),
                                      child: Text(
                                        'Advance/Overpayment',
                                        style: TextStyle(
                                          color: AppTheme.successColor
                                              .withValues(alpha: 0.8),
                                          fontSize: 12,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                                    ),
                                  if (!tenant.active)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 16),
                                      child: Container(
                                        padding: const EdgeInsets.all(12),
                                        decoration: BoxDecoration(
                                          color: AppTheme.primaryColor
                                              .withValues(alpha: 0.05),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border: Border.all(
                                            color: AppTheme.primaryColor
                                                .withValues(alpha: 0.1),
                                          ),
                                        ),
                                        child: Column(
                                          children: [
                                            _buildBalanceRow(
                                              'Total Stay',
                                              '$stayDays Days',
                                              AppTheme.secondaryTextColor,
                                            ),
                                            _buildBalanceRow(
                                              'Stay Cost',
                                              'د.إ${totalDue.toStringAsFixed(0)}',
                                              AppTheme.secondaryTextColor,
                                            ),
                                            if (totalRefunded > 0)
                                              _buildBalanceRow(
                                                'Money Returned',
                                                'د.إ${totalRefunded.toStringAsFixed(0)}',
                                                AppTheme.warningColor,
                                              ),
                                          ],
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 32),

                            // Monthly Breakdown
                            Text(
                              'Monthly Breakdown',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.textColor,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            ..._buildMonthlyBreakdown(tenant, payments),
                            const SizedBox(height: 32),

                            // Activity History
                            Text(
                              'Activity History',
                              style: Theme.of(context)
                                  .textTheme
                                  .titleLarge
                                  ?.copyWith(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.textColor,
                                  ),
                            ),
                            const SizedBox(height: 16),
                            if (payments.isEmpty && expenses.isEmpty)
                              Container(
                                padding: const EdgeInsets.all(24),
                                decoration: AppTheme.cardDecoration,
                                child: const Center(
                                  child: Text(
                                    'No history recorded',
                                    style: TextStyle(
                                      color: AppTheme.secondaryTextColor,
                                    ),
                                  ),
                                ),
                              )
                            else
                              ..._buildActivityHistory(payments, expenses),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }
          }

          return const SizedBox.shrink();
        },
      ),
    );
  }

  List<Widget> _buildMonthlyBreakdown(
    TenantModel tenant,
    List<PaymentModel> allPayments,
  ) {
    final now = DateTime.now();
    final joiningDate = tenant.joiningDate;
    final startMonth = DateTime(joiningDate.year, joiningDate.month);
    final currentMonth = DateTime(now.year, now.month);

    List<Widget> monthCards = [];
    DateTime month = currentMonth;

    // Build list from current month backwards to joining month
    while (month.isAfter(startMonth) || month.isAtSameMomentAs(startMonth)) {
      final monthKey =
          '${month.year}-${month.month.toString().padLeft(2, '0')}';
      final monthName = DateFormat('MMMM yyyy').format(month);

      // Calculate expected rent for this month
      final expectedRent = BillingSnapshot.rentForMonth(tenant, month);

      // Calculate total paid for this month
      final monthPayments =
          allPayments.where((p) => p.paymentMonth == monthKey).toList();
      // Discounts given with payments settle rent like money does.
      final totalPaid = monthPayments.fold<double>(
        0,
        (sum, p) => sum + p.settled,
      );

      // Calculate balance for this month
      final monthBalance = expectedRent - totalPaid;

      // Determine status color
      Color statusColor;
      String statusText;
      if (monthBalance <= 0) {
        statusColor = AppTheme.successColor;
        statusText = totalPaid > expectedRent ? 'Overpaid' : 'Paid';
      } else if (totalPaid > 0) {
        statusColor = AppTheme.warningColor;
        statusText = 'Partial';
      } else {
        statusColor = AppTheme.errorColor;
        statusText = 'Unpaid';
      }

      monthCards.add(
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(16),
          decoration: AppTheme.cardDecoration,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    monthName,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.textColor,
                    ),
                  ),
                  IconButton(
                      tooltip: 'WhatsApp, invoice & receipts',
                      icon: const Icon(CupertinoIcons.square_arrow_up),
                      onPressed: () =>
                          openTenantSharing(context, tenant, month: monthKey)),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      statusText,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Expected:',
                    style: TextStyle(
                      color: AppTheme.secondaryTextColor,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    'د.إ${expectedRent.toStringAsFixed(0)}',
                    style: const TextStyle(
                      color: AppTheme.textColor,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Paid:',
                    style: TextStyle(
                      color: AppTheme.secondaryTextColor,
                      fontSize: 14,
                    ),
                  ),
                  Text(
                    'د.إ${totalPaid.toStringAsFixed(0)}',
                    style: TextStyle(
                      color: totalPaid > 0
                          ? AppTheme.successColor
                          : AppTheme.secondaryTextColor,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ],
              ),
              if (monthBalance != 0) ...[
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      monthBalance > 0 ? 'Balance:' : 'Excess:',
                      style: const TextStyle(
                        color: AppTheme.secondaryTextColor,
                        fontSize: 14,
                      ),
                    ),
                    Text(
                      'د.إ${monthBalance.abs().toStringAsFixed(0)}',
                      style: TextStyle(
                        color: monthBalance > 0
                            ? AppTheme.errorColor
                            : AppTheme.successColor,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      );

      // Move to previous month
      month = DateTime(month.year, month.month - 1);
    }

    return monthCards;
  }

  Widget _buildBalanceRow(
    String label,
    String value,
    Color valueColor, {
    bool isBold = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 16,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
              color: AppTheme.secondaryTextColor,
            ),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: 18,
              fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
              color: valueColor,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildActivityHistory(
      List<PaymentModel> payments, List<ExpenseModel> expenses) {
    // Combine and sort by date descending
    final List<dynamic> combined = [...payments, ...expenses];
    combined.sort((a, b) {
      final dateA = (a is PaymentModel) ? a.paidDate : (a as ExpenseModel).date;
      final dateB = (b is PaymentModel) ? b.paidDate : (b as ExpenseModel).date;
      return dateB.compareTo(dateA);
    });

    return combined.map((item) {
      if (item is PaymentModel) return _buildPaymentItem(item);
      return _buildExpenseItem(item as ExpenseModel);
    }).toList();
  }

  Widget _buildPaymentItem(PaymentModel payment) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration,
      child: ListTile(
        onTap: () {
          final state = context.read<ManagementBloc>().state;
          if (state is ManagementLoaded) {
            final tenant = state.tenants
                .where((tenant) => tenant.tenantId == payment.tenantId)
                .firstOrNull;
            if (tenant != null) {
              openTenantSharing(context, tenant, payment: payment);
            }
          }
        },
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 8,
        ),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: AppTheme.successColor.withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            CupertinoIcons.checkmark,
            color: AppTheme.successColor,
            size: 20,
          ),
        ),
        title: Text(
          'د.إ${payment.amount.toStringAsFixed(0)}',
          style: const TextStyle(
            fontWeight: FontWeight.bold,
          ),
        ),
        subtitle: Text(
          'Rent Payment (${payment.paymentMonth})',
          style: const TextStyle(
            color: AppTheme.secondaryTextColor,
          ),
        ),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(
            DateFormat('dd MMM yyyy').format(payment.paidDate),
            style: const TextStyle(
              fontSize: 12,
              color: AppTheme.secondaryTextColor,
            ),
          ),
          IconButton(
              tooltip: 'Payment receipt',
              icon: const Icon(CupertinoIcons.doc_text),
              onPressed: () {
                final state = context.read<ManagementBloc>().state;
                if (state is ManagementLoaded) {
                  final tenant = state.tenants
                      .where((tenant) => tenant.tenantId == payment.tenantId)
                      .firstOrNull;
                  if (tenant != null) {
                    openTenantSharing(context, tenant, payment: payment);
                  }
                }
              })
        ]),
      ),
    );
  }

  Widget _buildExpenseItem(ExpenseModel expense) {
    final isRefund = expense.expenseType == ExpenseType.refund;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: AppTheme.cardDecoration,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 20,
          vertical: 8,
        ),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: (isRefund ? AppTheme.warningColor : AppTheme.errorColor)
                .withValues(alpha: 0.1),
            shape: BoxShape.circle,
          ),
          child: Icon(
            isRefund
                ? CupertinoIcons.arrow_uturn_left
                : CupertinoIcons.money_dollar_circle,
            color: isRefund ? AppTheme.warningColor : AppTheme.errorColor,
            size: 20,
          ),
        ),
        title: Text(
          'د.إ${expense.amount.toStringAsFixed(0)}',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: isRefund ? AppTheme.warningColor : AppTheme.errorColor,
          ),
        ),
        subtitle: Text(
          isRefund
              ? 'Money Returned (Refund)'
              : expense.description ?? 'Expense',
          style: const TextStyle(
            color: AppTheme.secondaryTextColor,
          ),
        ),
        trailing: Text(
          DateFormat('dd MMM yyyy').format(expense.date),
          style: const TextStyle(
            fontSize: 12,
            color: AppTheme.secondaryTextColor,
          ),
        ),
      ),
    );
  }

  void _showAddPaymentDialog(BuildContext context) {
    final managementBloc = context.read<ManagementBloc>();
    final amountController = TextEditingController();
    final discountController = TextEditingController();
    DateTime selectedDate = DateTime.now();
    String selectedMonth =
        '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}';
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
                    const Text(
                      'Add Payment',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Record a new payment for this tenant',
                      style: TextStyle(color: AppTheme.secondaryTextColor),
                    ),
                    const SizedBox(height: 24),
                    TextField(
                      controller: amountController,
                      decoration: const InputDecoration(
                        labelText: 'Payment Amount',
                        prefixIcon: Icon(CupertinoIcons.money_dollar_circle),
                      ),
                      keyboardType: TextInputType.number,
                      enabled: !isSubmitting,
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: discountController,
                      decoration: const InputDecoration(
                        labelText: 'Discount (optional)',
                        helperText: 'Rent waived for this month, not received',
                        prefixIcon: Icon(CupertinoIcons.tag),
                      ),
                      keyboardType: TextInputType.number,
                      enabled: !isSubmitting,
                    ),
                    const SizedBox(height: 16),
                    InkWell(
                      onTap: isSubmitting
                          ? null
                          : () async {
                              final date = await showDatePicker(
                                context: context,
                                initialDate: selectedDate,
                                firstDate: DateTime(2020),
                                lastDate: DateTime.now(),
                                builder: (context, child) {
                                  return Theme(
                                    data: Theme.of(context).copyWith(
                                      colorScheme: const ColorScheme.light(
                                        primary: AppTheme.primaryColor,
                                        onPrimary: Colors.white,
                                        onSurface: AppTheme.textColor,
                                      ),
                                    ),
                                    child: child!,
                                  );
                                },
                              );
                              if (date != null) {
                                setState(() {
                                  selectedDate = date;
                                  selectedMonth =
                                      '${date.year}-${date.month.toString().padLeft(2, '0')}';
                                });
                              }
                            },
                      child: Container(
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
                                  'Payment Date',
                                  style: TextStyle(
                                    color: AppTheme.secondaryTextColor,
                                    fontSize: 12,
                                  ),
                                ),
                                Text(
                                  DateFormat('dd MMM yyyy')
                                      .format(selectedDate),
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
                    ),
                    const SizedBox(height: 32),
                    ElevatedButton(
                      onPressed: isSubmitting
                          ? null
                          : () async {
                              final amount =
                                  parseMoney(amountController.text) ?? 0;
                              final discount =
                                  parseMoney(discountController.text) ?? 0;
                              if (amount <= 0 && discount <= 0) return;

                              setState(() {
                                isSubmitting = true;
                              });

                              final payment = PaymentModel(
                                tenantId: widget.tenantId,
                                amount: amount,
                                discount: discount,
                                paymentMonth: selectedMonth,
                                paidDate: selectedDate,
                              );

                              managementBloc.add(AddPayment(payment));

                              await Future.delayed(
                                  const Duration(milliseconds: 500));

                              if (context.mounted) {
                                Navigator.pop(context);
                                managementBloc.add(
                                  LoadTenantBalance(widget.tenantId),
                                );
                              }
                            },
                      style: ElevatedButton.styleFrom(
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
}
