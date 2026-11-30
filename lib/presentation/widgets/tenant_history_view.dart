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
const _line = Color(0xFFEDEDED);

/// Everything this customer has done with you, across every stay: the rooms
/// they lived in (a timeline) and the money that moved (grouped by month).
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
    final first = history.stays.isEmpty
        ? null
        : history.stays
            .map((s) => s.joiningDate)
            .reduce((a, b) => a.isBefore(b) ? a : b);
    final stays = history.stays.length;

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: ListView(
          key: PageStorageKey('tenant-history-${tenant.tenantId}'),
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            if (first != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Text(
                    '$stays ${stays == 1 ? 'stay' : 'stays'} · '
                    'with you since ${_date.format(first)}',
                    key: const ValueKey('history-summary'),
                    style: const TextStyle(
                        color: AppTheme.secondaryTextColor, fontSize: 13)),
              ),
            _HistoryHeading('Room history',
                trailing: rooms.isEmpty ? null : '${rooms.length}'),
            if (rooms.isEmpty)
              const _EmptyHistory('No room stays recorded.')
            else
              _Group(children: [
                for (final (i, room) in rooms.indexed)
                  _roomRow(room.stay, room.location,
                      first: i == 0, last: i == rooms.length - 1),
              ]),
            const SizedBox(height: 24),
            _HistoryHeading('Payment history',
                trailing: payments.isEmpty ? null : '${payments.length}'),
            if (payments.isEmpty)
              const _EmptyHistory('No payments recorded yet.'),
            ..._groupByMonth(payments),
          ],
        ),
      ),
    );
  }

  Widget _roomRow(TenantModel stay, TenantLocation location,
      {required bool first, required bool last}) {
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
    return _RoomEntry(
      title: roomName,
      current: end == null && stay.active,
      first: first,
      last: last,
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

  List<(DateTime?, Widget)> _paymentRows(
      BuildContext context, TenantHistory history) {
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
          color: AppTheme.secondaryTextColor,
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
          color:
              payment.isExtra ? AppTheme.secondaryColor : AppTheme.successColor,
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
          color: AppTheme.warningColor,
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
    return rows;
  }

  /// Rows under month headings, newest first; undated rows last.
  static List<Widget> _groupByMonth(List<(DateTime?, Widget)> rows) {
    final out = <Widget>[];
    String? heading;
    var group = <Widget>[];
    void flush() {
      if (group.isEmpty) return;
      out
        ..add(_MonthHeading(heading!))
        ..add(_Group(children: group));
      group = [];
    }

    for (final (date, row) in rows) {
      final label = date == null ? 'Date not recorded' : _month.format(date);
      if (label != heading) {
        flush();
        heading = label;
      }
      group.add(row);
    }
    flush();
    return out;
  }
}

class _HistoryHeading extends StatelessWidget {
  final String title;
  final String? trailing;
  const _HistoryHeading(this.title, {this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
        child: Row(children: [
          Flexible(
            child: Text(title,
                style: const TextStyle(
                    color: AppTheme.textColor,
                    fontSize: 17,
                    fontWeight: FontWeight.w700)),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            Text(trailing!,
                style: const TextStyle(
                    color: AppTheme.secondaryTextColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ],
        ]),
      );
}

class _MonthHeading extends StatelessWidget {
  final String label;
  const _MonthHeading(this.label);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
        child: Text(label.toUpperCase(),
            style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                letterSpacing: 1.1,
                color: AppTheme.secondaryTextColor)),
      );
}

class _EmptyHistory extends StatelessWidget {
  final String message;
  const _EmptyHistory(this.message);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: _line)),
        child: Text(message,
            style: const TextStyle(color: AppTheme.secondaryTextColor)),
      );
}

/// Rows in one white card, separated by hairlines.
class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: Colors.white,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: _line)),
          child: Column(children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 60, color: _line),
              children[i],
            ],
          ]),
        ),
      );
}

/// One room on the timeline: a dot on a vertical line, the current room
/// highlighted and marked "Now".
class _RoomEntry extends StatelessWidget {
  final String title;
  final List<String> details;
  final bool current, first, last;
  const _RoomEntry({
    required this.title,
    required this.details,
    required this.current,
    required this.first,
    required this.last,
  });

  @override
  Widget build(BuildContext context) {
    final dot = current ? AppTheme.primaryColor : const Color(0xFFC7C7C7);
    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SizedBox(
          width: 44,
          child: Column(children: [
            Expanded(
                child: Container(
                    width: 2, color: first ? Colors.transparent : _line)),
            Container(
              width: current ? 14 : 10,
              height: current ? 14 : 10,
              decoration: BoxDecoration(
                color: current ? dot : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: dot, width: 2),
              ),
            ),
            Expanded(
                child: Container(
                    width: 2, color: last ? Colors.transparent : _line)),
          ]),
        ),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(4, 12, 16, 12),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Flexible(
                  child: Text(title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.textColor)),
                ),
                if (current) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                        color: AppTheme.primaryColor.withValues(alpha: .1),
                        borderRadius: BorderRadius.circular(999)),
                    child: const Text('Now',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryColor)),
                  ),
                ],
              ]),
              const SizedBox(height: 2),
              for (final line in details)
                Text(line,
                    style: const TextStyle(
                        fontSize: 13,
                        height: 1.4,
                        color: AppTheme.secondaryTextColor)),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// A payment, refund or deposit: a coloured icon, what and how much, then
/// the date and context on one line.
class _HistoryRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final List<String> details;
  final VoidCallback? onTap;
  const _HistoryRow({
    required this.icon,
    required this.color,
    required this.title,
    required this.details,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
          child: Row(children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: color.withValues(alpha: .1),
              child: Icon(icon, size: 17, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textColor)),
                    const SizedBox(height: 2),
                    Text(details.join(' · '),
                        style: const TextStyle(
                            fontSize: 13,
                            height: 1.35,
                            color: AppTheme.secondaryTextColor)),
                  ]),
            ),
            if (onTap != null) ...[
              const SizedBox(width: 8),
              const Icon(CupertinoIcons.doc_text,
                  size: 18, color: AppTheme.secondaryTextColor),
            ],
          ]),
        ),
      );
}
