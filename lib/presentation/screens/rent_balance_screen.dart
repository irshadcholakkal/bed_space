/// The selected stay's rent and the customer's room and payment history.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/billing_snapshot.dart';
import '../../data/models/booking_model.dart';
import '../../data/models/expense_model.dart';
import '../../data/models/payment_model.dart';
import '../../data/models/tenant_history.dart';
import '../../data/models/tenant_ledger.dart';
import '../../data/models/tenant_model.dart';
import '../theme/app_theme.dart';
import '../widgets/employee_mark_chip.dart';
import '../widgets/form_sheet.dart';
import '../widgets/page_status.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/sharing_actions.dart';
import '../widgets/tenant_history_view.dart';
import '../widgets/add_tenant_form.dart' show bedLabel, ordinalDay;
import '../widgets/tenant_dialogs.dart'
    show showCheckoutDialog, showDeleteTenantDialog, showEditTenantDialog;
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

const _line = Color(0xFFEDEDED);
final _day = DateFormat('d MMM');
final _fullDay = DateFormat('d MMM yyyy');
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
        final stay =
            state.tenants.where((t) => t.tenantId == tenantId).firstOrNull;
        final booking =
            state.bookings.where((b) => b.bookingId == tenantId).firstOrNull;
        final tenant = stay ?? booking?.toTenant();
        if (tenant == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Tenant')),
            body: state.isLoading
                ? const SkeletonDetail()
                : const Center(child: Text('Tenant not found.')),
          );
        }
        final roomModel =
            state.rooms.where((r) => r.roomId == tenant.roomId).firstOrNull;
        final roomBeds =
            state.beds.where((b) => b.roomId == tenant.roomId).toList();
        final bedModel =
            roomBeds.where((b) => b.bedId == tenant.bedId).firstOrNull;
        final place = [
          roomModel?.displayName(state.rooms),
          if (roomModel != null && bedModel != null)
            bedLabel(roomModel, bedModel, roomBeds),
          state.buildings
              .where((b) => b.buildingId == tenant.buildingId)
              .firstOrNull
              ?.buildingName,
        ].nonNulls.where((s) => s.isNotEmpty).join(' · ');
        final (status, statusColor) = switch ((stay, booking?.status)) {
          (null, BookingStatus.cancelled) => (
              'Booking cancelled',
              AppTheme.secondaryTextColor
            ),
          (null, BookingStatus.reserved) => (
              'Reserved',
              AppTheme.secondaryColor
            ),
          _ when tenant.isCheckedOut => (
              'Checked out',
              AppTheme.secondaryTextColor
            ),
          _ when !tenant.active => ('Inactive', AppTheme.secondaryTextColor),
          _ when tenant.checkoutDate != null => (
              'Leaves ${_day.format(tenant.checkoutDate!)}',
              Colors.orange
            ),
          _ => ('Active', AppTheme.successColor),
        };
        final hasBalance = stay != null && (stay.active || stay.isCheckedOut);
        final ledger = hasBalance
            ? TenantLedger.build(
                tenant: tenant,
                payments: paymentsWithBookingRent(
                  state.payments,
                  [if (booking != null) booking],
                ).toList(),
                expenses: state.expenses,
                now: clock(),
              )
            : null;
        final history = RefreshIndicator(
          color: AppTheme.primaryColor,
          onRefresh: () => refreshWorkspace(context),
          child: TenantHistoryView(state: state, tenant: tenant),
        );
        final header = _ProfileHeader(
          tenant: tenant,
          place: place,
          status: status,
          statusColor: statusColor,
          showRent: stay != null,
          onShare: hasBalance ? () => openTenantSharing(context, tenant) : null,
        );

        final screen = Scaffold(
          backgroundColor: _page,
          appBar: AppBar(
            backgroundColor: _page,
            scrolledUnderElevation: 0,
            title: const Text('Tenant'),
            actions: [
              if (stay != null && stay.active)
                PopupMenuButton<String>(
                  tooltip: 'More actions',
                  icon: const Icon(CupertinoIcons.ellipsis_vertical),
                  onSelected: (action) => action == 'edit'
                      ? showEditTenantDialog(context, stay)
                      : showCheckoutDialog(context, stay, state.payments),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit details')),
                    PopupMenuItem(value: 'checkout', child: Text('Check out')),
                  ],
                ),
            ],
          ),
          body: hasBalance
              ? NestedScrollView(
                  headerSliverBuilder: (context, _) => [
                    SliverToBoxAdapter(child: _centred(header)),
                    const SliverPersistentHeader(
                        pinned: true, delegate: _TabsHeader()),
                  ],
                  body: TabBarView(children: [
                    _rentView(
                        context,
                        ledger!,
                        state.payments
                            .where((p) =>
                                p.tenantId == tenantId ||
                                p.paymentId == 'booking_rent_$tenantId')
                            .toList()),
                    history,
                  ]),
                )
              : NestedScrollView(
                  headerSliverBuilder: (context, _) =>
                      [SliverToBoxAdapter(child: _centred(header))],
                  body: history,
                ),
        );
        return hasBalance
            ? DefaultTabController(length: 2, child: screen)
            : screen;
      });

  static Widget _centred(Widget child) => Center(
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860), child: child),
      );

  Widget _rentView(BuildContext context, TenantLedger ledger,
      List<PaymentModel> stayPayments) {
    final tenant = ledger.tenant;
    final payments = _history(ledger);
    return RefreshIndicator(
      color: AppTheme.primaryColor,
      onRefresh: () => refreshWorkspace(context),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: ListView(
            key: PageStorageKey('tenant-rent-$tenantId'),
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
            children: [
              _Summary(ledger: ledger),
              if (tenant.active) ...[
                const SizedBox(height: 24),
                const _SectionTitle('Upcoming', trailing: 'next 3 months'),
                _UpcomingCard(ledger: ledger),
                const SizedBox(height: 24),
                _SectionTitle('Monthly extras',
                    trailing: tenant.monthlyExtras.isEmpty
                        ? null
                        : '${tenant.monthlyExtras.length}'),
                _ExtrasCard(ledger: ledger),
              ] else if (tenant.monthlyExtras.isNotEmpty) ...[
                const SizedBox(height: 24),
                const _SectionTitle('Monthly extras'),
                _ExtrasCard(ledger: ledger),
              ],
              const SizedBox(height: 24),
              _SectionTitle('Months', trailing: '${ledger.months.length}'),
              _Card(children: [
                for (final month in ledger.months)
                  _MonthRow(
                      month: month,
                      now: ledger.now,
                      onRecord: () => showRecordPaymentSheet(context, ledger,
                          month: month.month)),
              ]),
              const SizedBox(height: 24),
              _SectionTitle('Payments',
                  trailing: payments.isEmpty ? null : '${payments.length}'),
              _PaymentsCard(items: payments, tenant: tenant),
              const SizedBox(height: 40),
              _DeleteTenantButton(tenant: tenant, payments: stayPayments),
            ],
          ),
        ),
      ),
    );
  }

  static List<Object> _history(TenantLedger ledger) {
    DateTime date(Object item) =>
        item is PaymentModel ? item.paidDate : (item as ExpenseModel).date;
    return [...ledger.payments, ...ledger.extras, ...ledger.refunds]
      ..sort((a, b) => date(b).compareTo(date(a)));
  }
}

const _page = Color(0xFFF7F7F5);

/// Last item on the details page: permanently deletes the stay and clears
/// its payments, refunds and booking from the accounts.
class _DeleteTenantButton extends StatelessWidget {
  final TenantModel tenant;
  final List<PaymentModel> payments;
  const _DeleteTenantButton({required this.tenant, required this.payments});

  Future<void> _delete(BuildContext context) async {
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final deleted = await showDeleteTenantDialog(
      context,
      tenant,
      paymentCount: payments.length,
      paymentTotal: payments.fold(0.0, (sum, p) => sum + p.amount),
    );
    if (!deleted) return;
    router.canPop() ? router.pop() : router.go('/tenants');
    messenger?.showSnackBar(
        SnackBar(content: Text('${tenant.tenantName} was deleted')));
  }

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: () => _delete(context),
        icon: const Icon(CupertinoIcons.trash, size: 18),
        label: const Text('Delete tenant'),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppTheme.errorColor,
          side: const BorderSide(color: AppTheme.errorColor),
          padding: const EdgeInsets.symmetric(vertical: 14),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
      );
}

/// Who the tenant is, where they stay, and one-tap ways to reach them.
class _ProfileHeader extends StatelessWidget {
  final TenantModel tenant;
  final String place;
  final String status;
  final Color statusColor;

  /// False for a booking that never became a stay: no rent facts yet.
  final bool showRent;
  final VoidCallback? onShare;
  const _ProfileHeader({
    required this.tenant,
    required this.place,
    required this.status,
    required this.statusColor,
    required this.showRent,
    this.onShare,
  });

  String get _initials {
    final parts = tenant.tenantName.trim().split(RegExp(r'\s+'));
    return parts
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
  }

  @override
  Widget build(BuildContext context) {
    final phone = tenant.phone.trim();
    final rent = tenant.rentAmount - tenant.monthlyDiscount;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          CircleAvatar(
            radius: 26,
            backgroundColor: AppTheme.primaryColor.withValues(alpha: .1),
            child: Text(_initials.isEmpty ? '?' : _initials,
                style: const TextStyle(
                    color: AppTheme.primaryColor,
                    fontWeight: FontWeight.w700,
                    fontSize: 18)),
          ),
          const SizedBox(width: 14),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tenant.tenantName,
                  key: const ValueKey('tenant-name'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textColor)),
              const SizedBox(height: 4),
              Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                          color: statusColor.withValues(alpha: .12),
                          borderRadius: BorderRadius.circular(999)),
                      child: Text(status,
                          key: const ValueKey('tenant-status'),
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: statusColor)),
                    ),
                    if (place.isNotEmpty)
                      Text(place,
                          style: const TextStyle(
                              fontSize: 13,
                              color: AppTheme.secondaryTextColor)),
                  ]),
              EmployeeMarkChip.tenant(tenant.tenantId),
            ]),
          ),
        ]),
        if (phone.isNotEmpty || onShare != null) ...[
          const SizedBox(height: 14),
          Row(children: [
            if (phone.isNotEmpty) ...[
              _Contact(
                  icon: CupertinoIcons.phone,
                  label: 'Call',
                  onTap: () => launchUrl(Uri(scheme: 'tel', path: phone))),
              const SizedBox(width: 8),
              _Contact(
                  icon: CupertinoIcons.chat_bubble,
                  label: 'WhatsApp',
                  color: const Color(0xff128c7e),
                  onTap: () => openTenantWhatsApp(context, tenant)),
            ],
            if (onShare != null) ...[
              if (phone.isNotEmpty) const SizedBox(width: 8),
              _Contact(
                  icon: CupertinoIcons.doc_text,
                  label: 'Invoice',
                  onTap: onShare!),
            ],
          ]),
        ],
        if (showRent) ...[
          const SizedBox(height: 12),
          // One swipeable line, so the header stays short on small phones.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final (i, fact) in [
                _Figure('Moved in', _fullDay.format(tenant.joiningDate)),
                _Figure(
                    'Rent',
                    tenant.monthlyDiscount > 0
                        ? '${formatMoney(rent)}/mo · ${formatMoney(tenant.monthlyDiscount)} off'
                        : '${formatMoney(rent)}/mo'),
                _Figure('Due on', 'the ${ordinalDay(tenant.rentDueDay)}'),
                if (phone.isNotEmpty) _Figure('Phone', phone),
              ].indexed) ...[
                if (i > 0)
                  Container(
                      width: 1,
                      height: 28,
                      margin: const EdgeInsets.symmetric(horizontal: 14),
                      color: _line),
                fact,
              ],
            ]),
          ),
        ],
      ]),
    );
  }
}

/// A compact contact button: icon beside label.
class _Contact extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _Contact(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.color = AppTheme.textColor});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: _line)),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon, size: 17, color: color),
                const SizedBox(width: 6),
                Flexible(
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: color))),
              ]),
            ),
          ),
        ),
      );
}

/// The Rent / History tabs, pinned under the app bar while scrolling.
class _TabsHeader extends SliverPersistentHeaderDelegate {
  const _TabsHeader();
  static const _height = 48.0;
  @override
  double get minExtent => _height;
  @override
  double get maxExtent => _height;
  @override
  bool shouldRebuild(covariant SliverPersistentHeaderDelegate old) => false;

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) => Container(
        color: _page,
        alignment: Alignment.center,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: TabBar(
              dividerColor: _line,
              indicatorSize: TabBarIndicatorSize.tab,
              labelStyle: TextStyle(fontWeight: FontWeight.w700),
              tabs: [Tab(text: 'Rent'), Tab(text: 'History')],
            ),
          ),
        ),
      );
}

/// Payments and refunds for this stay; the newest five first, the rest on
/// request.
class _PaymentsCard extends StatefulWidget {
  final List<Object> items;
  final TenantModel tenant;
  const _PaymentsCard({required this.items, required this.tenant});
  @override
  State<_PaymentsCard> createState() => _PaymentsCardState();
}

class _PaymentsCardState extends State<_PaymentsCard> {
  static const _preview = 5;
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) {
      return const _Card(children: [
        Padding(
          padding: EdgeInsets.all(20),
          child: Text('No payments recorded yet.',
              style: TextStyle(color: AppTheme.secondaryTextColor)),
        ),
      ]);
    }
    final shown = _all ? items : items.take(_preview).toList();
    return _Card(children: [
      for (final item in shown)
        if (item is PaymentModel && item.isExtra)
          _ExtraPaymentRow(payment: item)
        else if (item is PaymentModel)
          _PaymentRow(payment: item, tenant: widget.tenant)
        else
          _RefundRow(refund: item as ExpenseModel),
      if (items.length > _preview)
        TextButton(
          onPressed: () => setState(() => _all = !_all),
          child: Text(_all ? 'Show fewer' : 'Show all ${items.length}'),
        ),
    ]);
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
            OutlinedButton.icon(
              onPressed: () => showExtraPaymentSheet(context, ledger),
              icon: const Icon(CupertinoIcons.tag, size: 18),
              label: const Text('Extra payment'),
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
      Container(
        color: const Color(0xFFFAFAFA),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Wrap(spacing: 24, runSpacing: 10, children: [
          _Figure('Rent so far', formatMoney(ledger.rentCharged)),
          _Figure('Paid', formatMoney(ledger.paid)),
          if (ledger.discounts > 0)
            _Figure('Discounts', formatMoney(ledger.discounts)),
          if (ledger.extrasReceived > 0)
            _Figure('Extras received', formatMoney(ledger.extrasReceived)),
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
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: month.rent <= 0
                      ? 1
                      : (month.paid / month.rent).clamp(0.0, 1.0),
                  minHeight: 4,
                  color: color,
                  backgroundColor: const Color(0xFFF0F0F0),
                ),
              ),
            ]),
          ),
          const SizedBox(width: 8),
          // Shrinks on small screens with large text instead of overflowing.
          Flexible(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(status,
                  textAlign: TextAlign.end,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600, color: color)),
              if (open)
                TextButton(
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: onRecord,
                  child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text('Record ${formatMoney(month.due)}')),
                ),
            ]),
          ),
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
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text([
            'For ${forMonth == null ? payment.paymentMonth : _monthName.format(forMonth)}',
            if (payment.discount > 0)
              '${formatMoney(payment.discount)} discount',
          ].join(' · ')),
          EmployeeMarkChip.payment(payment.paymentId),
        ],
      ),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(_fullDay.format(payment.paidDate),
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
        trailing: Text(_fullDay.format(refund.date),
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

String _monthKey(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}';
DateTime _monthDate(String key) =>
    DateTime.tryParse('$key-01') ?? DateTime(2000);

/// Suggested names for extras, after the tenant's own.
const _extraSuggestions = [
  'Electricity',
  'Water',
  'Internet',
  'Parking',
  'Laundry',
  'Cleaning',
  'Late fee',
  'Damage',
  'Key / card',
];

/// Rent and monthly extras due in the next three months, soonest first.
class _UpcomingCard extends StatelessWidget {
  final TenantLedger ledger;
  const _UpcomingCard({required this.ledger});

  String _when(UpcomingPayment item) {
    final today = DateUtils.dateOnly(ledger.now);
    final days = item.dueDate.difference(today).inDays;
    final date = _day.format(item.dueDate);
    if (days < 0) return 'Was due $date';
    if (days == 0) return 'Due today';
    if (days == 1) return 'Due tomorrow';
    return 'Due $date · in $days days';
  }

  @override
  Widget build(BuildContext context) {
    final items = ledger.upcoming();
    if (items.isEmpty) {
      final ahead = ledger.paidAheadThrough();
      return _Card(children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            const Icon(CupertinoIcons.checkmark_seal,
                size: 20, color: AppTheme.successColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                  ahead == null
                      ? 'Nothing due in the next 3 months.'
                      : 'Rent paid through ${_monthName.format(_monthDate(ahead))}.',
                  style: const TextStyle(color: AppTheme.textColor)),
            ),
          ]),
        ),
      ]);
    }
    final today = DateUtils.dateOnly(ledger.now);
    final total = items.fold(0.0, (sum, item) => sum + item.amount);
    return _Card(children: [
      for (final item in items)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(children: [
            CircleAvatar(
              radius: 16,
              backgroundColor: (item.isRent
                      ? AppTheme.primaryColor
                      : AppTheme.secondaryColor)
                  .withValues(alpha: .1),
              child: Icon(
                  item.isRent ? CupertinoIcons.house : CupertinoIcons.tag,
                  size: 15,
                  color: item.isRent
                      ? AppTheme.primaryColor
                      : AppTheme.secondaryColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${item.label} · ${DateFormat('MMMM').format(_monthDate(item.month))}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textColor)),
                    const SizedBox(height: 2),
                    Text(
                        item.isRent
                            ? _when(item)
                            : '${_when(item)} · monthly extra',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 12,
                            color: item.dueDate.isBefore(today)
                                ? AppTheme.errorColor
                                : AppTheme.secondaryTextColor)),
                  ]),
            ),
            const SizedBox(width: 8),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(formatMoney(item.amount),
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: AppTheme.textColor)),
              TextButton(
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    textStyle: const TextStyle(
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none)),
                onPressed: () => item.isRent
                    ? showRecordPaymentSheet(context, ledger, month: item.month)
                    : showExtraPaymentSheet(context, ledger,
                        label: item.extra!.label,
                        amount: item.amount,
                        month: item.month),
                child: const Text('Record'),
              ),
            ]),
          ]),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Row(children: [
          const Expanded(
            child: Text('Total coming up',
                style: TextStyle(
                    fontSize: 13, color: AppTheme.secondaryTextColor)),
          ),
          Text(formatMoney(total),
              style: const TextStyle(
                  fontWeight: FontWeight.w700, color: AppTheme.textColor)),
        ]),
      ),
    ]);
  }
}

/// The tenant's regular monthly extras, with add, edit and stop.
class _ExtrasCard extends StatelessWidget {
  final TenantLedger ledger;
  const _ExtrasCard({required this.ledger});

  TenantModel get tenant => ledger.tenant;

  void _save(BuildContext context, List<MonthlyExtra> extras) => context
      .read<ManagementBloc>()
      .add(UpdateTenant(tenant.copyWith(monthlyExtras: extras)));

  Future<void> _stop(BuildContext context, MonthlyExtra extra) async {
    final thisMonth = _monthKey(ledger.now);
    // Not started yet: nothing to keep, so it is simply removed.
    final remove = extra.fromMonth.compareTo(thisMonth) > 0;
    final next = DateFormat('MMMM')
        .format(DateTime(ledger.now.year, ledger.now.month + 1));
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(remove ? 'Remove ${extra.label}?' : 'Stop ${extra.label}?'),
        content: Text(remove
            ? 'It has not started yet, so it will be removed.'
            : '${extra.label} is still expected this month, and no longer '
                'from $next. Payments already received are kept.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(remove ? 'Remove' : 'Stop')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    _save(context, [
      for (final e in tenant.monthlyExtras)
        if (e.id != extra.id)
          e
        else if (!remove)
          e.copyWith(untilMonth: thisMonth),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final thisMonth = _monthKey(ledger.now);
    String month(String key) => DateFormat('MMM yyyy').format(_monthDate(key));
    final extras = [...tenant.monthlyExtras]
      ..sort((a, b) => a.label.toLowerCase().compareTo(b.label.toLowerCase()));
    return _Card(children: [
      if (extras.isEmpty)
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
          child: Text(
              'Regular amounts collected every month besides rent, like '
              'parking or internet. They show in Upcoming each month.',
              style:
                  TextStyle(fontSize: 13, color: AppTheme.secondaryTextColor)),
        ),
      for (final extra in extras)
        Builder(builder: (context) {
          final ended = extra.untilMonth != null &&
              extra.untilMonth!.compareTo(thisMonth) < 0;
          final starts = extra.fromMonth.compareTo(thisMonth) > 0;
          return ListTile(
            contentPadding: const EdgeInsets.only(left: 16, right: 4),
            leading: CircleAvatar(
              radius: 16,
              backgroundColor: AppTheme.secondaryColor.withValues(alpha: .1),
              child: Icon(CupertinoIcons.repeat,
                  size: 15,
                  color: ended
                      ? AppTheme.secondaryTextColor
                      : AppTheme.secondaryColor),
            ),
            title: Text(extra.label,
                style: TextStyle(
                    fontWeight: FontWeight.w600,
                    color: ended
                        ? AppTheme.secondaryTextColor
                        : AppTheme.textColor)),
            subtitle: Text([
              '${formatMoney(extra.amount)} a month',
              if (ended)
                'ended ${month(extra.untilMonth!)}'
              else if (starts)
                'starts ${month(extra.fromMonth)}'
              else if (extra.untilMonth != null)
                'last month ${month(extra.untilMonth!)}'
              else
                'since ${month(extra.fromMonth)}',
            ].join(' · ')),
            trailing: tenant.active
                ? PopupMenuButton<String>(
                    tooltip: 'Actions for ${extra.label}',
                    icon:
                        const Icon(CupertinoIcons.ellipsis_vertical, size: 18),
                    onSelected: (action) => action == 'edit'
                        ? showMonthlyExtraSheet(context, ledger, extra: extra)
                        : _stop(context, extra),
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Edit')),
                      if (!ended)
                        PopupMenuItem(
                            value: 'stop',
                            child: Text(starts ? 'Remove' : 'Stop')),
                    ],
                  )
                : null,
          );
        }),
      if (tenant.active)
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 6),
          child: Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none)),
              onPressed: () => showMonthlyExtraSheet(context, ledger),
              icon: const Icon(CupertinoIcons.add, size: 18),
              label: const Text('Add monthly extra'),
            ),
          ),
        ),
    ]);
  }
}

class _ExtraPaymentRow extends StatelessWidget {
  final PaymentModel payment;
  const _ExtraPaymentRow({required this.payment});

  Future<void> _delete(BuildContext context) async {
    final bloc = context.read<ManagementBloc>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this extra payment?'),
        content: Text('${payment.label} · ${formatMoney(payment.amount)} '
            'received ${_day.format(payment.paidDate)} will be removed.'),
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
    if (ok != true || payment.paymentId == null) return;
    bloc.add(DeletePayment(payment.paymentId!));
    messenger
        ?.showSnackBar(const SnackBar(content: Text('Extra payment deleted.')));
  }

  @override
  Widget build(BuildContext context) => ListTile(
        contentPadding: const EdgeInsets.only(left: 16, right: 4),
        leading: CircleAvatar(
          radius: 16,
          backgroundColor: AppTheme.secondaryColor.withValues(alpha: .1),
          child: const Icon(CupertinoIcons.tag,
              size: 15, color: AppTheme.secondaryColor),
        ),
        title: Text(formatMoney(payment.amount),
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${payment.label} · for '
            '${DateFormat('MMMM').format(_monthDate(payment.paymentMonth))}'),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          Text(_fullDay.format(payment.paidDate),
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.secondaryTextColor)),
          PopupMenuButton<String>(
            tooltip: 'Actions for this extra payment',
            icon: const Icon(CupertinoIcons.ellipsis_vertical, size: 18),
            onSelected: (_) => _delete(context),
            itemBuilder: (_) => const [
              PopupMenuItem(
                  value: 'delete',
                  child: Text('Delete',
                      style: TextStyle(color: AppTheme.errorColor))),
            ],
          ),
        ]),
      );
}

/// Name suggestions for an extra: the tenant's monthly extras, labels used
/// before, then common ones, without repeats.
List<String> _labelChoices(TenantLedger ledger) {
  final seen = <String>{};
  return [
    for (final label in [
      ...ledger.tenant.monthlyExtras.map((e) => e.label),
      ...ledger.extras.map((p) => p.label),
      ..._extraSuggestions,
    ])
      if (seen.add(label.toLowerCase())) label,
  ].take(10).toList();
}

class _LabelField extends StatelessWidget {
  final TextEditingController controller;
  final List<String> choices;
  final ValueChanged<String> onPicked;
  final VoidCallback onChanged;
  const _LabelField(
      {required this.controller,
      required this.choices,
      required this.onPicked,
      required this.onChanged});

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          controller: controller,
          textCapitalization: TextCapitalization.sentences,
          maxLength: 40,
          onChanged: (_) => onChanged(),
          decoration: const InputDecoration(
              labelText: 'What it is for', hintText: 'e.g. Parking'),
        ),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final label in choices)
            ChoiceChip(
              label: Text(label),
              selected:
                  controller.text.trim().toLowerCase() == label.toLowerCase(),
              onSelected: (_) => onPicked(label),
            ),
        ]),
      ]);
}

String _plain(double v) =>
    v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

/// Record money received for something other than rent.
void showExtraPaymentSheet(BuildContext context, TenantLedger ledger,
    {String? label, double? amount, String? month}) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: ExtraPaymentForm(
              ledger: ledger,
              initialLabel: label,
              initialAmount: amount,
              initialMonth: month)));
}

/// The extra-payment form. Public for tests.
class ExtraPaymentForm extends StatefulWidget {
  final TenantLedger ledger;
  final String? initialLabel;
  final double? initialAmount;
  final String? initialMonth;
  const ExtraPaymentForm(
      {super.key,
      required this.ledger,
      this.initialLabel,
      this.initialAmount,
      this.initialMonth});

  @override
  State<ExtraPaymentForm> createState() => _ExtraPaymentFormState();
}

class _ExtraPaymentFormState extends State<ExtraPaymentForm> {
  TenantLedger get _ledger => widget.ledger;
  late final _label = TextEditingController(text: widget.initialLabel ?? '');
  late final _amount = TextEditingController(
      text: widget.initialAmount == null ? '' : _plain(widget.initialAmount!));
  late String _month = widget.initialMonth ?? _monthKey(_ledger.now);
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  String? _error;

  late final List<String> _months = {
    _monthKey(DateTime(_ledger.now.year, _ledger.now.month - 1)),
    _monthKey(_ledger.now),
    _monthKey(DateTime(_ledger.now.year, _ledger.now.month + 1)),
    if (widget.initialMonth != null) widget.initialMonth!,
  }.toList()
    ..sort();

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _pick(String label) => setState(() {
        _label.text = label;
        _error = null;
        // A monthly extra fills in what is still expected for the month.
        final extra = _ledger.tenant.monthlyExtras
            .where((e) => e.label.toLowerCase() == label.toLowerCase())
            .firstOrNull;
        if (extra != null && _amount.text.trim().isEmpty) {
          final left = extra.amount - _ledger.extraReceived(label, _month);
          if (left > 0) _amount.text = _plain(left);
        }
      });

  void _save() {
    final label = _label.text.trim();
    final amount = parseMoney(_amount.text);
    if (label.isEmpty) {
      setState(() => _error = 'Say what the payment is for.');
      return;
    }
    if (label.toLowerCase() == 'rent') {
      setState(() => _error = 'Use Record payment for rent.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter the amount received.');
      return;
    }
    context.read<ManagementBloc>().add(AddPayment(PaymentModel(
          tenantId: _ledger.tenant.tenantId!,
          amount: amount,
          paymentMonth: _month,
          paidDate: _date,
          label: label,
        )));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(
        SnackBar(content: Text('$label · ${formatMoney(amount)} recorded.')));
  }

  @override
  Widget build(BuildContext context) {
    final amount = parseMoney(_amount.text) ?? 0;
    final label = _label.text.trim();
    return FormSheet(
      title: 'Extra payment',
      subtitle: _ledger.tenant.tenantName,
      summary: label.isEmpty || amount <= 0
          ? null
          : '$label · ${formatMoney(amount)} for '
              '${DateFormat('MMMM').format(_monthDate(_month))}. '
              'Not counted as rent.',
      error: _error,
      actionLabel: 'Record extra payment',
      onAction: _save,
      children: [
        FormSection(
            title: 'For',
            hint: 'Anything besides rent, e.g. electricity or a late fee.',
            children: [
              _LabelField(
                  controller: _label,
                  choices: _labelChoices(_ledger),
                  onPicked: _pick,
                  onChanged: () => setState(() => _error = null)),
            ]),
        FormSection(title: 'Amount', children: [
          MoneyField(
              controller: _amount,
              label: 'Amount received',
              onChanged: (_) => setState(() => _error = null)),
        ]),
        FormSection(title: 'Month', children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in _months)
              ChoiceChip(
                label: Text(DateFormat('MMM yyyy').format(_monthDate(m))),
                selected: m == _month,
                onSelected: (_) => setState(() => _month = m),
              ),
          ]),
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

/// Add or edit a regular monthly extra on the tenant.
void showMonthlyExtraSheet(BuildContext context, TenantLedger ledger,
    {MonthlyExtra? extra}) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc, child: MonthlyExtraForm(ledger: ledger, extra: extra)));
}

/// The monthly-extra form. Public for tests.
class MonthlyExtraForm extends StatefulWidget {
  final TenantLedger ledger;
  final MonthlyExtra? extra;
  const MonthlyExtraForm({super.key, required this.ledger, this.extra});

  @override
  State<MonthlyExtraForm> createState() => _MonthlyExtraFormState();
}

class _MonthlyExtraFormState extends State<MonthlyExtraForm> {
  TenantLedger get _ledger => widget.ledger;
  late final _label = TextEditingController(text: widget.extra?.label ?? '');
  late final _amount = TextEditingController(
      text: widget.extra == null ? '' : _plain(widget.extra!.amount));
  late String _from = widget.extra?.fromMonth ?? _monthKey(_ledger.now);
  String? _error;

  late final List<String> _starts = {
    _monthKey(_ledger.now),
    _monthKey(DateTime(_ledger.now.year, _ledger.now.month + 1)),
    if (widget.extra != null) widget.extra!.fromMonth,
  }.toList()
    ..sort();

  @override
  void dispose() {
    _label.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _save() {
    final label = _label.text.trim();
    final amount = parseMoney(_amount.text);
    if (label.isEmpty) {
      setState(() => _error = 'Give the extra a name, e.g. Parking.');
      return;
    }
    if (label.toLowerCase() == 'rent') {
      setState(() => _error = 'Rent is already collected every month.');
      return;
    }
    final tenant = _ledger.tenant;
    final thisMonth = _monthKey(_ledger.now);
    if (tenant.monthlyExtras.any((e) =>
        e.id != widget.extra?.id &&
        e.label.toLowerCase() == label.toLowerCase() &&
        (e.untilMonth == null || e.untilMonth!.compareTo(thisMonth) >= 0))) {
      setState(() => _error = '$label is already a monthly extra.');
      return;
    }
    if (amount == null || amount <= 0) {
      setState(() => _error = 'Enter the monthly amount.');
      return;
    }
    final saved = widget.extra
            ?.copyWith(label: label, amount: amount, fromMonth: _from) ??
        MonthlyExtra(
            id: const Uuid().v4(),
            label: label,
            amount: amount,
            fromMonth: _from);
    context.read<ManagementBloc>().add(UpdateTenant(tenant.copyWith(
          monthlyExtras: [
            for (final e in tenant.monthlyExtras)
              if (e.id != saved.id) e,
            saved,
          ],
        )));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(
        content: Text(widget.extra == null
            ? '$label added: ${formatMoney(amount)} a month.'
            : '$label updated.')));
  }

  @override
  Widget build(BuildContext context) {
    final amount = parseMoney(_amount.text) ?? 0;
    final label = _label.text.trim();
    return FormSheet(
      title: widget.extra == null ? 'Add monthly extra' : 'Edit monthly extra',
      subtitle: _ledger.tenant.tenantName,
      summary: label.isEmpty || amount <= 0
          ? null
          : '$label · ${formatMoney(amount)} every month from '
              '${DateFormat('MMMM').format(_monthDate(_from))}, due with rent.',
      error: _error,
      actionLabel: widget.extra == null ? 'Add extra' : 'Save changes',
      onAction: _save,
      children: [
        FormSection(
            title: 'For',
            hint: 'Shown in Upcoming each month. Never counted as owed.',
            children: [
              _LabelField(
                  controller: _label,
                  choices: [
                    for (final l in _extraSuggestions.take(6))
                      if (!_ledger.tenant.monthlyExtras.any((e) =>
                          e.id != widget.extra?.id &&
                          e.label.toLowerCase() == l.toLowerCase()))
                        l
                  ],
                  onPicked: (l) => setState(() {
                        _label.text = l;
                        _error = null;
                      }),
                  onChanged: () => setState(() => _error = null)),
            ]),
        FormSection(title: 'Amount', children: [
          MoneyField(
              controller: _amount,
              label: 'Every month',
              onChanged: (_) => setState(() => _error = null)),
        ]),
        FormSection(title: 'Starts', children: [
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in _starts)
              ChoiceChip(
                label: Text(DateFormat('MMMM yyyy').format(_monthDate(m))),
                selected: m == _from,
                onSelected: (_) => setState(() => _from = m),
              ),
          ]),
        ]),
      ],
    );
  }
}
