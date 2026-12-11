/// Tenant add, edit, check-out and delete dialogs.
library;

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/tenant_model.dart';
import '../../data/models/payment_model.dart';
import '../theme/app_theme.dart';
import 'add_tenant_form.dart';
import 'edit_tenant_form.dart';
import '../../data/services/app_currency.dart';

/// Opens the add-tenant form, optionally with a bed already chosen.
void showAddTenantDialog(
  BuildContext context, {
  String? preSelectedBuildingId,
  String? preSelectedRoomId,
  String? preSelectedBedId,
  double? preSelectedRentAmount,
  TenantModel? returningTenant,
}) =>
    showAddTenantForm(context,
        buildingId: preSelectedBuildingId,
        roomId: preSelectedRoomId,
        bedId: preSelectedBedId,
        rent: preSelectedRentAmount,
        returningTenant: returningTenant);

/// Opens the edit-tenant form.
void showEditTenantDialog(BuildContext context, TenantModel tenant) =>
    showEditTenantForm(context, tenant);

void showCheckoutDialog(
  BuildContext context,
  TenantModel tenant,
  List<PaymentModel> allPayments,
) {
  final managementBloc = context.read<ManagementBloc>();

  // Initial calculation setup
  DateTime now = DateTime.now();
  DateTime today = DateTime(now.year, now.month, now.day);
  DateTime checkoutDate = today;
  bool giveBackBalance = false;

  // Fixed calculations for initial static values
  final joiningDate = DateTime(
    tenant.joiningDate.year,
    tenant.joiningDate.month,
    tenant.joiningDate.day,
  );
  final tenantPayments =
      // Rent only: extra payments (parking, electricity…) are not rent.
      allPayments
          .where((p) => p.tenantId == tenant.tenantId && !p.isExtra)
          .toList();
  final totalPaid = tenantPayments.fold<double>(
    0,
    (sum, p) => sum + p.amount,
  );

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => BlocProvider.value(
      value: managementBloc,
      child: StatefulBuilder(
        builder: (context, setModalState) {
          // Recalculate based on current state (checkoutDate)
          final stayDuration = checkoutDate.difference(joiningDate).inDays + 1;
          final stayDays = stayDuration > 0 ? stayDuration : 0;

          // Prorated Rent Calculation
          // Using 30 days as a standard month for daily rate
          final dailyRate = tenant.rentAmount / 30;
          final totalProratedDue = dailyRate * stayDays;

          // Total amount they should have paid vs what they actually paid
          final rentBalance = totalProratedDue - totalPaid;

          // Advance is always handled separately or added to balance
          final advanceAmount = tenant.advanceAmount;

          // Final settlement calculation
          // positive = Collect more, negative = Refund needed
          final calculatedSettlement = rentBalance - advanceAmount;

          // If giveBackBalance is true and calculatedSettlement is negative,
          // we will record the absolute value as a refund expense.
          final actualRefund = (giveBackBalance && calculatedSettlement < 0)
              ? calculatedSettlement.abs()
              : 0.0;

          return Container(
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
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
                Row(
                  children: [
                    const Icon(CupertinoIcons.square_arrow_right,
                        color: AppTheme.warningColor),
                    const SizedBox(width: 12),
                    const Text(
                      'Checkout Tenant',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  tenant.tenantName,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryColor,
                  ),
                ),
                const SizedBox(height: 16),
                InkWell(
                  onTap: () async {
                    final pickedDate = await showDatePicker(
                      context: context,
                      initialDate: checkoutDate,
                      firstDate: joiningDate,
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (pickedDate != null) {
                      setModalState(() => checkoutDate = pickedDate);
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Checkout Date',
                      prefixIcon: Icon(CupertinoIcons.calendar),
                    ),
                    child: Text(
                      DateFormat('dd MMM yyyy').format(checkoutDate),
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                _buildSettlementRow('Joining Date',
                    DateFormat('dd MMM yyyy').format(joiningDate)),
                _buildSettlementRow('Stay Duration', '$stayDays Days'),
                _buildSettlementRow(
                    'Total Paid', 'د.إ${totalPaid.toStringAsFixed(0)}',
                    valueColor: AppTheme.successColor),
                _buildSettlementRow('Prorated Rent',
                    'د.إ${totalProratedDue.toStringAsFixed(0)}'),
                _buildSettlementRow(
                    'Advance Amount', 'د.إ${advanceAmount.toStringAsFixed(0)}',
                    valueColor: AppTheme.secondaryColor),
                const Divider(height: 24),
                _buildSettlementRow(
                  calculatedSettlement >= 0
                      ? 'Collect Remaining'
                      : 'Refund Outstanding',
                  'د.إ${calculatedSettlement.abs().toStringAsFixed(0)}',
                  valueColor: calculatedSettlement >= 0
                      ? AppTheme.errorColor
                      : AppTheme.successColor,
                  isBold: true,
                ),
                if (calculatedSettlement < 0) ...[
                  const SizedBox(height: 16),
                  CheckboxListTile(
                    value: giveBackBalance,
                    activeColor: AppTheme.primaryColor,
                    title: const Text(
                      'Give back balance rent',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: Text(
                      'Subtract د.إ${calculatedSettlement.abs().toStringAsFixed(0)} from income',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onChanged: (val) {
                      setModalState(() => giveBackBalance = val ?? false);
                    },
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    final now = DateTime.now();
                    final today = DateTime(now.year, now.month, now.day);
                    final checkoutDateOnly = DateTime(
                      checkoutDate.year,
                      checkoutDate.month,
                      checkoutDate.day,
                    );
                    final isFuture = checkoutDateOnly.isAfter(today);

                    managementBloc.add(CheckoutTenant(
                      tenant,
                      checkoutDate: checkoutDate,
                      refundAmount: actualRefund > 0 ? actualRefund : null,
                    ));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(isFuture
                            ? '${tenant.tenantName} checkout scheduled for ${DateFormat('dd MMM yyyy').format(checkoutDate)}'
                            : '${tenant.tenantName} checked out successfully'),
                        backgroundColor: AppTheme.successColor,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.warningColor,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Confirm Checkout'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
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
          );
        },
      ),
    ),
  );
}

Widget _buildSettlementRow(
  String label,
  String value, {
  Color? valueColor,
  bool isBold = false,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: AppTheme.secondaryTextColor,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            color: valueColor ?? AppTheme.secondaryTextColor,
          ),
        ),
      ],
    ),
  );
}

/// Asks before permanently deleting a stay and everything recorded against
/// it. The button stays locked for [_deleteWait] seconds and until "DELETE"
/// is typed. Completes with true once the delete has been sent.
Future<bool> showDeleteTenantDialog(
  BuildContext context,
  TenantModel tenant, {
  int paymentCount = 0,
  double paymentTotal = 0,
}) async {
  final managementBloc = context.read<ManagementBloc>();
  final confirmed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _DeleteTenantSheet(
      tenant: tenant,
      paymentCount: paymentCount,
      paymentTotal: paymentTotal,
    ),
  );
  if (confirmed != true || tenant.tenantId == null) return false;
  managementBloc.add(DeleteTenant(tenant.tenantId!));
  return true;
}

const _deleteWait = 8;
const _deleteWord = 'DELETE';

class _DeleteTenantSheet extends StatefulWidget {
  final TenantModel tenant;
  final int paymentCount;
  final double paymentTotal;
  const _DeleteTenantSheet({
    required this.tenant,
    required this.paymentCount,
    required this.paymentTotal,
  });

  @override
  State<_DeleteTenantSheet> createState() => _DeleteTenantSheetState();
}

class _DeleteTenantSheetState extends State<_DeleteTenantSheet> {
  final _controller = TextEditingController();
  Timer? _timer;
  int _secondsLeft = _deleteWait;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      setState(() => _secondsLeft--);
      if (_secondsLeft <= 0) timer.cancel();
    });
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  bool get _ready =>
      _secondsLeft <= 0 && _controller.text.trim() == _deleteWord;

  @override
  Widget build(BuildContext context) {
    final money = NumberFormat('#,##0.##');
    final count = widget.paymentCount;
    final payments = count == 0
        ? 'Any payments, refunds and the booking for this stay'
        : '$count payment${count == 1 ? '' : 's'} '
            '(${AppCurrency.code} ${money.format(widget.paymentTotal)}), refunds and the '
            'booking for this stay';
    const body = TextStyle(color: AppTheme.secondaryTextColor, fontSize: 15);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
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
                'Delete ${widget.tenant.tenantName}?',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.errorColor,
                ),
              ),
              const SizedBox(height: 12),
              const Text('This permanently removes:', style: body),
              const SizedBox(height: 8),
              _bullet('The tenant and this stay', body),
              _bullet(payments, body),
              _bullet('These amounts from your accounts and reports', body),
              const SizedBox(height: 8),
              const Text(
                  'The bed will be marked vacant. This cannot be undone.',
                  style: body),
              const SizedBox(height: 20),
              TextField(
                controller: _controller,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                decoration: InputDecoration(
                  labelText: 'Type $_deleteWord to confirm',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
              ),
              const SizedBox(height: 20),
              ElevatedButton(
                onPressed: _ready ? () => Navigator.pop(context, true) : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.errorColor,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(_secondsLeft > 0
                    ? 'Delete permanently (${_secondsLeft}s)'
                    : 'Delete permanently'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => Navigator.pop(context, false),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Cancel'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Widget _bullet(String text, TextStyle style) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('•  ', style: style),
          Expanded(child: Text(text, style: style)),
        ]),
      );
}
