import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/models/booking_model.dart';
import '../../data/models/expense_model.dart';
import '../../data/models/tenant_history.dart';
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'add_tenant_form.dart' show bedLabel;
import 'form_sheet.dart' show formatMoney;
import 'sharing_actions.dart';

final _date = DateFormat('d MMM yyyy');
final _month = DateFormat('MMMM yyyy');

class TenantHistoryView extends StatelessWidget {
  final ManagementLoaded state;
  final TenantModel tenant;

  const TenantHistoryView({
    super.key,
    required this.state,
    required this.tenant,
  });

  @override
  Widget build(BuildContext context) {
    final history = TenantHistory.forCustomer(
        selected: tenant, tenants: state.tenants, bookings: state.bookings);
    final rooms = [
      for (final stay in history.stays)
        for (final (index, location) in stay.locationHistory.indexed)
          (stay: stay, location: location, index: index),
    ]..sort((a, b) {
        final date = b.location.startedOn.compareTo(a.location.startedOn);
        return date != 0 ? date : b.index.compareTo(a.index);
      });
    final payments = _paymentRows(context, history);

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          key: PageStorageKey('tenant-history-${tenant.tenantId}'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (tenant.phone.trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(tenant.phone,
                    style: const TextStyle(color: AppTheme.secondaryTextColor)),
              ),
            const _HistoryHeading('Room history'),
            if (rooms.isEmpty) const _EmptyHistory('No room stays recorded.'),
            for (final room in rooms) _roomRow(room.stay, room.location),
            const SizedBox(height: 16),
            const _HistoryHeading('Payment history'),
            if (payments.isEmpty)
              const _EmptyHistory('No payments recorded yet.'),
            ...payments,
          ],
        ),
      ),
    );
  }

  Widget _roomRow(TenantModel stay, TenantLocation location) {
    final room =
        state.rooms.where((r) => r.roomId == location.roomId).firstOrNull;
    final building = state.buildings
        .where((b) => b.buildingId == location.buildingId)
        .firstOrNull;
    final beds = state.beds.where((b) => b.roomId == location.roomId).toList();
    final bed = beds.where((b) => b.bedId == location.bedId).firstOrNull;
    final roomName = location.roomName ??
        room?.displayName(state.rooms) ??
        'Room unavailable';
    final via = [
      location.buildingName ?? building?.buildingName,
      location.bedName ??
          (room != null && bed != null ? bedLabel(room, bed, beds) : null),
    ].nonNulls.where((name) => name.isNotEmpty).join(' · ');
    final checkout = stay.checkoutDate;
    final end = location.endedOn;
    return _HistoryRow(
      icon: CupertinoIcons.bed_double,
      title: roomName,
      details: [
        if (via.isNotEmpty) via,
        if (location.datesEstimated)
          'Room assignment date not recorded'
        else if (end != null)
          '${_date.format(location.startedOn)} – ${_date.format(end)}'
        else
          'From ${_date.format(location.startedOn)}',
        if (location.datesEstimated)
          'Stay started ${_date.format(stay.joiningDate)}',
        if (location.datesEstimated &&
            end != null &&
            (stay.active || end != checkout))
          'Until ${_date.format(end)}',
        if (end == null && stay.active)
          checkout == null
              ? 'Checked in'
              : 'Checkout scheduled for ${_date.format(checkout)}',
        if (!stay.active && checkout == null && end == null)
          'Checkout date not recorded',
        if (location.datesEstimated && !stay.active && checkout != null)
          'Checked out ${_date.format(checkout)}',
      ],
    );
  }

  List<Widget> _paymentRows(BuildContext context, TenantHistory history) {
    final bookings = {
      for (final booking in history.bookings) booking.bookingId: booking
    };
    final stays = history.stays.map((stay) => stay.tenantId).toSet();
    final rows = <(DateTime?, Widget)>[];
    final multipleRecords = history.records.length > 1;
    String? recordLabel(String? id) {
      if (!multipleRecords) return null;
      final record = history.records[id];
      if (record == null) return null;
      final label = stays.contains(id)
          ? 'Stay from'
          : bookings[id]?.status == BookingStatus.cancelled
              ? 'Cancelled booking for'
              : 'Booking for';
      return '$label ${_date.format(record.joiningDate)}';
    }

    void addDeposit(String id, double amount, DateTime? date) {
      rows.add((
        date,
        _HistoryRow(
          title:
              '${date == null ? 'Deposit on file' : 'Deposit'} · ${formatMoney(amount)}',
          icon: CupertinoIcons.lock_shield,
          details: [
            date == null ? 'Payment date not recorded' : _date.format(date),
            if (recordLabel(id) case final label?) label,
          ],
        ),
      ));
    }

    for (final payment
        in paymentsWithBookingRent(state.payments, history.bookings)) {
      final stay = history.records[payment.tenantId];
      if (stay == null) continue;
      final month = DateTime.tryParse('${payment.paymentMonth}-01');
      rows.add((
        payment.paidDate,
        _HistoryRow(
          title:
              '${payment.isExtra ? payment.label : 'Rent payment'} · ${formatMoney(payment.amount)}',
          icon:
              payment.isExtra ? CupertinoIcons.tag : CupertinoIcons.creditcard,
          details: [
            _date.format(payment.paidDate),
            if (month != null) 'For ${_month.format(month)}',
            if (payment.discount > 0)
              '${formatMoney(payment.discount)} discount',
            if (recordLabel(payment.tenantId) case final label?) label,
          ],
          onTap: payment.isExtra
              ? null
              : () => openTenantSharing(context, stay, payment: payment),
        ),
      ));
    }
    for (final refund in state.expenses) {
      if (refund.expenseType != ExpenseType.refund ||
          !history.records.containsKey(refund.tenantId)) {
        continue;
      }
      rows.add((
        refund.date,
        _HistoryRow(
          title: 'Refund · ${formatMoney(refund.amount)}',
          icon: CupertinoIcons.arrow_uturn_left,
          details: [
            _date.format(refund.date),
            if (recordLabel(refund.tenantId) case final label?) label,
          ],
        ),
      ));
    }
    for (final entry in history.records.entries) {
      final booking = bookings[entry.key];
      final bookedDeposit = booking?.advanceAmount ?? 0;
      if (booking != null && bookedDeposit > 0) {
        addDeposit(entry.key, bookedDeposit, booking.paymentDate);
      }
      final depositOnFile = entry.value.advanceAmount;
      if (depositOnFile > 0 && depositOnFile != bookedDeposit) {
        addDeposit(entry.key, depositOnFile, null);
      }
    }
    rows.sort((a, b) => switch ((a.$1, b.$1)) {
          (final a?, final b?) => b.compareTo(a),
          (null, null) => 0,
          (null, _) => 1,
          (_, null) => -1,
        });
    return [for (final row in rows) row.$2];
  }
}

class _HistoryHeading extends StatelessWidget {
  final String title;
  const _HistoryHeading(this.title);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(title,
            style: const TextStyle(
                color: AppTheme.textColor,
                fontSize: 16,
                fontWeight: FontWeight.w700)),
      );
}

class _EmptyHistory extends StatelessWidget {
  final String message;
  const _EmptyHistory(this.message);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(message,
            style: const TextStyle(color: AppTheme.secondaryTextColor)),
      );
}

class _HistoryRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final List<String> details;
  final VoidCallback? onTap;
  const _HistoryRow({
    required this.icon,
    required this.title,
    required this.details,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Material(
          color: Colors.white,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: const BorderSide(color: Color(0xFFEDEDED))),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            onTap: onTap,
            leading: Icon(icon, color: AppTheme.secondaryTextColor),
            title: Text(title,
                style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(details.join('\n')),
            trailing: onTap == null
                ? null
                : const Icon(CupertinoIcons.doc_text, size: 18),
          ),
        ),
      );
}
