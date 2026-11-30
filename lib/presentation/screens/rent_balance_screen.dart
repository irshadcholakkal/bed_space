/// Per-tenant rent: what is owed, month by month, and every payment.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/billing_snapshot.dart';
import '../../data/models/expense_model.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/tenant_ledger.dart';
import '../../data/models/tenant_model.dart';
import '../theme/app_theme.dart';
import '../widgets/form_sheet.dart';
import '../widgets/page_status.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/sharing_actions.dart';

const _line = Color(0xFFEDEDED);
final _day = DateFormat('d MMM');
final _monthName = DateFormat('MMMM yyyy');

/// What a month's status means, in words and colour.
(String, Color) _monthStatus(BillingSnapshot month, DateTime now) =>
    switch (month.status(now)) {
      'Overpaid' => ('Paid + extra', AppTheme.successColor),
      'Paid' => ('Paid', AppTheme.successColor),
      'Partially paid' when DateUtils.dateOnly(now).isAfter(month.dueDate) => (
          'Part paid · late',
          AppTheme.errorColor
        ),
      'Partially paid' => ('Part paid', Colors.orange),
      'Overdue' => ('Overdue', AppTheme.errorColor),
      'Due today' => ('Due today', Colors.orange),
      _ => ('Due ${_day.format(month.dueDate)}', AppTheme.secondaryTextColor),
    };

class RentBalanceScreen extends StatelessWidget {
  final String tenantId;

  /// Replaceable in tests.
  final DateTime Function() clock;
  const RentBalanceScreen(
      {super.key, required this.tenantId, this.clock = DateTime.now});

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        if (state is! ManagementLoaded) {
          return const Scaffold(body: SkeletonDetail());
        }
        final tenant =
            state.tenants.where((t) => t.tenantId == tenantId).firstOrNull ??
                state.bookings
                    .where((b) => b.bookingId == tenantId)
                    .map((b) => b.toTenant())
                    .firstOrNull;
        if (tenant == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Rent')),
            body: state.isLoading
                ? const SkeletonDetail()
                : const Center(child: Text('Tenant not found.')),
          );
        }
        final ledger = TenantLedger.build(
            tenant: tenant,
            payments: [
              ...state.payments,
              ...state.bookings
                  .where((b) => b.bookingId == tenantId)
                  .map((b) => b.rentPayment)
                  .whereType<PaymentModel>(),
            ],
            expenses: state.expenses,
            now: clock());
        final room = state.rooms
            .where((r) => r.roomId == tenant.roomId)
            .firstOrNull
            ?.displayName(state.rooms);

        return Scaffold(
          backgroundColor: AppTheme.backgroundColor,
          appBar: AppBar(
            backgroundColor: AppTheme.backgroundColor,
            scrolledUnderElevation: 0,
            title:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tenant.tenantName,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              Text(
                  [
                    if (room != null) room,
                    tenant.active ? 'Rent' : 'Checked out',
                  ].join(' · '),
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.secondaryTextColor)),
            ]),
            actions: [
              IconButton(
                tooltip: 'WhatsApp, invoice & receipts',
                icon: const Icon(CupertinoIcons.square_arrow_up),
                onPressed: () => openTenantSharing(context, tenant),
              ),
            ],
          ),
          body: RefreshIndicator(
            color: AppTheme.primaryColor,
            onRefresh: () => refreshWorkspace(context),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                _Summary(ledger: ledger),
                const SizedBox(height: 20),
                _SectionTitle('Months', trailing: '${ledger.months.length}'),
                _Card(children: [
                  for (final month in ledger.months)
                    _MonthRow(
                        month: month,
                        now: ledger.now,
                        onRecord: () => showRecordPaymentSheet(context, ledger,
                            month: month.month)),
                ]),
                const SizedBox(height: 20),
                _SectionTitle('Payments',
                    trailing: ledger.payments.isEmpty
                        ? null
                        : '${ledger.payments.length}'),
                if (ledger.payments.isEmpty && ledger.refunds.isEmpty)
                  const _Card(children: [
                    Padding(
                      padding: EdgeInsets.all(20),
                      child: Text('No payments recorded yet.',
                          style: TextStyle(color: AppTheme.secondaryTextColor)),
                    ),
                  ])
                else
                  _Card(children: [
                    for (final item in _history(ledger))
                      if (item is PaymentModel)
                        _PaymentRow(payment: item, tenant: tenant)
                      else
                        _RefundRow(refund: item as ExpenseModel),
                  ]),
              ],
            ),
          ),
        );
      });

  static List<Object> _history(TenantLedger ledger) {
    DateTime date(Object item) =>
        item is PaymentModel ? item.paidDate : (item as ExpenseModel).date;
    return [...ledger.payments, ...ledger.refunds]
      ..sort((a, b) => date(b).compareTo(date(a)));
  }
}

/// The answer first: owed, paid up, or credit; then what to do about it.
class _Summary extends StatelessWidget {
  final TenantLedger ledger;
  const _Summary({required this.ledger});

  @override
  Widget build(BuildContext context) {
    final owed = ledger.owed;
    final overdue = ledger.overdue;
    final late = ledger.oldestOverdue;
    final (headline, color, note) = owed > 0
        ? (
            '${formatMoney(owed)} to pay',
            overdue > 0 ? AppTheme.errorColor : Colors.orange,
            overdue > 0
                ? '${formatMoney(overdue)} overdue since '
                    '${_day.format(late!.dueDate)}'
                    '${ledger.openMonths.length > 1 ? ' · ${ledger.openMonths.length} months open' : ''}'
                : 'Next due ${_day.format(ledger.openMonths.first.dueDate)}'
          )
        : ledger.credit > 0
            ? (
                '${formatMoney(ledger.credit)} paid ahead',
                AppTheme.successColor,
                'Counts towards future rent.'
              )
            : (
                'All paid up',
                AppTheme.successColor,
                'Nothing to pay right now.'
              );

    return _Card(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(headline,
              key: const ValueKey('rent-headline'),
              style: TextStyle(
                  fontSize: 26, fontWeight: FontWeight.w700, color: color)),
          const SizedBox(height: 2),
          Text(note,
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.secondaryTextColor)),
          const SizedBox(height: 14),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.icon(
              onPressed: () => showRecordPaymentSheet(context, ledger),
              icon: const Icon(CupertinoIcons.plus, size: 18),
              label: const Text('Record payment'),
            ),
            if (owed > 0)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xff128c7e)),
                onPressed: () => openTenantWhatsApp(context, ledger.tenant,
                    month: ledger.openMonths.first.month),
                icon: const Icon(CupertinoIcons.chat_bubble, size: 18),
                label: const Text('Remind'),
              ),
          ]),
        ]),
      ),
      const Divider(height: 1, color: _line),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Wrap(spacing: 20, runSpacing: 8, children: [
          _Figure('Rent so far', formatMoney(ledger.rentCharged)),
          _Figure('Paid', formatMoney(ledger.paid)),
          if (ledger.discounts > 0)
            _Figure('Discounts', formatMoney(ledger.discounts)),
          _Figure(
              ledger.tenant.active || ledger.refunded == 0
                  ? 'Deposit held'
                  : 'Deposit returned',
              formatMoney(ledger.tenant.active || ledger.refunded == 0
                  ? ledger.depositHeld
                  : ledger.refunded)),
        ]),
      ),
    ]);
  }
}

class _Figure extends StatelessWidget {
  final String label, value;
  const _Figure(this.label, this.value);

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label,
            style: const TextStyle(
                fontSize: 12, color: AppTheme.secondaryTextColor)),
        Text(value,
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: AppTheme.textColor)),
      ]);
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String? trailing;
  const _SectionTitle(this.title, {this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
        child: Text(
            '${title.toUpperCase()}${trailing == null ? '' : ' · $trailing'}',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppTheme.secondaryTextColor)),
      );
}

/// White rounded card with thin dividers between rows.
class _Card extends StatelessWidget {
  final List<Widget> children;
  const _Card({required this.children});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: _line),
        ),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 16, color: _line),
            children[i],
          ],
        ]),
      );
}

class _MonthRow extends StatelessWidget {
  final BillingSnapshot month;
  final DateTime now;
  final VoidCallback onRecord;
  const _MonthRow(
      {required this.month, required this.now, required this.onRecord});

  @override
  Widget build(BuildContext context) {
    final (status, color) = _monthStatus(month, now);
    final open = month.due > 0.005;
    return InkWell(
      onTap: () => openTenantSharing(context, month.tenant, month: month.month),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(_monthName.format(month.period),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, color: AppTheme.textColor)),
              const SizedBox(height: 2),
              Text(
                  'Paid ${formatMoney(month.paid)} of ${formatMoney(month.rent)}'
                  '${month.discount > 0 ? ' · ${formatMoney(month.discount)} off' : ''}',
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.secondaryTextColor)),
            ]),
          ),
          const SizedBox(width: 8),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(status,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color)),
            if (open)
              TextButton(
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8)),
                onPressed: onRecord,
                child: Text('Record ${formatMoney(month.due)}'),
              ),
          ]),
        ]),
      ),
    );
  }
}

class _PaymentRow extends StatelessWidget {
  final PaymentModel payment;
  final TenantModel tenant;
  const _PaymentRow({required this.payment, required this.tenant});

  @override
  Widget build(BuildContext context) {
    final forMonth = DateTime.tryParse('${payment.paymentMonth}-01');
    return ListTile(
      onTap: () => openTenantSharing(context, tenant, payment: payment),
      leading: const CircleAvatar(
        radius: 16,
        backgroundColor: Color(0x1A34C759),
        child: Icon(CupertinoIcons.checkmark,
            size: 16, color: AppTheme.successColor),
      ),
      title: Text(formatMoney(payment.amount),
          style: const TextStyle(fontWeight: FontWeight.w600)),
      subtitle: Text([
        'For ${forMonth == null ? payment.paymentMonth : DateFormat('MMMM').format(forMonth)}',
        if (payment.discount > 0) '${formatMoney(payment.discount)} discount',
      ].join(' · ')),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(_day.format(payment.paidDate),
            style: const TextStyle(
                fontSize: 12, color: AppTheme.secondaryTextColor)),
        const SizedBox(width: 4),
        const Icon(CupertinoIcons.doc_text,
            size: 18, color: AppTheme.secondaryTextColor),
      ]),
    );
  }
}

class _RefundRow extends StatelessWidget {
  final ExpenseModel refund;
  const _RefundRow({required this.refund});

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const CircleAvatar(
          radius: 16,
          backgroundColor: Color(0x1AFF9500),
          child: Icon(CupertinoIcons.arrow_uturn_left,
              size: 16, color: AppTheme.warningColor),
        ),
        title: Text(formatMoney(refund.amount),
            style: const TextStyle(
                fontWeight: FontWeight.w600, color: AppTheme.warningColor)),
        subtitle: const Text('Returned to tenant'),
        trailing: Text(_day.format(refund.date),
            style: const TextStyle(
                fontSize: 12, color: AppTheme.secondaryTextColor)),
      );
}

/// Record a payment against a chosen month. Without [month] it picks the
/// oldest month with rent to pay (or this month).
void showRecordPaymentSheet(BuildContext context, TenantLedger ledger,
    {String? month}) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: RecordPaymentForm(ledger: ledger, initialMonth: month)));
}

/// The record-payment form. Public for tests.
class RecordPaymentForm extends StatefulWidget {
  final TenantLedger ledger;
  final String? initialMonth;
  const RecordPaymentForm({super.key, required this.ledger, this.initialMonth});

  @override
  State<RecordPaymentForm> createState() => _RecordPaymentFormState();
}

class _RecordPaymentFormState extends State<RecordPaymentForm> {
  TenantLedger get _ledger => widget.ledger;

  /// Months to choose from: those with rent to pay, then this month and
  /// next (for advance payments), without repeats.
  late final List<BillingSnapshot> _choices = () {
    final now = _ledger.now;
    String key(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}';
    final keys = <String>{
      ..._ledger.openMonths.map((m) => m.month),
      if (_ledger.tenant.active) key(now),
      if (_ledger.tenant.active) key(DateTime(now.year, now.month + 1)),
      if (widget.initialMonth != null) widget.initialMonth!,
    };
    return [
      for (final k in keys)
        BillingSnapshot(
            tenant: _ledger.tenant,
            month: k,
            buildingName: '',
            roomName: '',
            payments: _ledger.payments),
    ]..sort((a, b) => a.month.compareTo(b.month));
  }();

  late String _month = widget.initialMonth ??
      (_ledger.openMonths.isNotEmpty
          ? _ledger.openMonths.first.month
          : _choices.first.month);
  late final _amount = TextEditingController(text: _suggested(_month));
  final _discount = TextEditingController();
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  bool _edited = false;
  String? _error;

  BillingSnapshot get _selected =>
      _choices.firstWhere((m) => m.month == _month);

  String _suggested(String month) {
    // Rounded to fils: a prorated 499.9999 becomes 500.
    final due =
        (_choices.firstWhere((m) => m.month == month).due * 100).round() / 100;
    if (due <= 0) return '';
    return due == due.roundToDouble()
        ? due.toStringAsFixed(0)
        : due.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _amount.dispose();
    _discount.dispose();
    super.dispose();
  }

  void _save() {
    final amount = _amount.text.trim().isEmpty ? 0.0 : parseMoney(_amount.text);
    final discount =
        _discount.text.trim().isEmpty ? 0.0 : parseMoney(_discount.text);
    if (amount == null || discount == null) {
      setState(() => _error = 'Enter valid amounts.');
      return;
    }
    if (amount <= 0 && discount <= 0) {
      setState(() => _error = 'Enter the amount received.');
      return;
    }
    context.read<ManagementBloc>().add(AddPayment(PaymentModel(
          tenantId: _ledger.tenant.tenantId!,
          amount: amount,
          discount: discount,
          paymentMonth: _month,
          paidDate: _date,
        )));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(
        content: Text('${formatMoney(amount)} recorded for '
            '${DateFormat('MMMM').format(_selected.period)}.')));
  }

  @override
  Widget build(BuildContext context) {
    final month = _selected;
    final amount = parseMoney(_amount.text) ?? 0;
    final discount = parseMoney(_discount.text) ?? 0;
    final left = month.due - amount - discount;
    final name = DateFormat('MMMM').format(month.period);
    return FormSheet(
      title: 'Record payment',
      subtitle: _ledger.tenant.tenantName,
      summary: amount + discount <= 0
          ? null
          : left > 0.005
              ? '$name: ${formatMoney(left)} still to pay after this'
              : left < -0.005
                  ? '$name paid in full, ${formatMoney(-left)} extra'
                  : '$name paid in full',
      error: _error,
      actionLabel: 'Record payment',
      onAction: _save,
      children: [
        FormSection(title: 'For month', children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final choice in _choices)
              ChoiceChip(
                key: ValueKey('month-${choice.month}'),
                label: Text(choice.due > 0.005
                    ? '${DateFormat('MMM yyyy').format(choice.period)} · '
                        '${formatMoney(choice.due)}'
                    : '${DateFormat('MMM yyyy').format(choice.period)} · paid'),
                selected: choice.month == _month,
                onSelected: (_) => setState(() {
                  _month = choice.month;
                  if (!_edited) _amount.text = _suggested(_month);
                  _error = null;
                }),
              ),
          ]),
        ]),
        FormSection(title: 'Amount', children: [
          MoneyField(
              controller: _amount,
              label: 'Amount received',
              helper: month.due > 0
                  ? '$name rent left: ${formatMoney(month.due)}'
                  : null,
              onChanged: (_) => setState(() {
                    _edited = true;
                    _error = null;
                  })),
          MoneyField(
              controller: _discount,
              label: 'Discount (optional)',
              helper: 'Rent waived for this month, not received',
              onChanged: (_) => setState(() => _error = null)),
        ]),
        FormSection(title: 'When', children: [
          QuickDateField(
            label: 'Received on',
            value: _date,
            shortcuts: const {0: 'Today', -1: 'Yesterday'},
            firstDate: DateTime(2020),
            lastDate: DateTime.now(),
            onChanged: (date) => setState(() => _date = date),
          ),
        ]),
      ],
    );
  }
}
