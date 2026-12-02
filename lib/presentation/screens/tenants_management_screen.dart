import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/billing_snapshot.dart';
import '../../data/models/tenant_history.dart' show currentStays;
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import '../widgets/add_tenant_form.dart' show bedLabel;
import '../widgets/page_status.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/sharing_actions.dart';
import '../widgets/tenant_dialogs.dart' as dialogs;
import '../widgets/tenant_transfer_dialog.dart';
import 'rooms_screen.dart' show naturalCompare;

const _ink = AppTheme.textColor;
const _muted = AppTheme.secondaryTextColor;
const _line = Color(0xFFEBEBEB);
const _page = Color(0xFFF7F7F7);
const _whatsApp = Color(0xFF128C7E);
const _maxContentWidth = 860.0;

final _money = NumberFormat('#,##0');
String _aed(double value) => 'د.إ ${_money.format(value.round())}';

/// This month's rent position for one tenant, most urgent first.
enum _Pay {
  overdue,
  lateHalf,
  dueToday,
  partial,
  dueSoon,
  upcoming,
  noRent,
  paid,
  overpaid,
}

enum _Filter {
  all,
  active,
  checkedOut,
  checkingOut,
  inactive,
  attention,
  dueSoon,
  paid
}

enum _Sort { urgency, name, room, dueDay }

const _filterLabels = {
  _Filter.all: 'All',
  _Filter.active: 'Active',
  _Filter.checkedOut: 'Checked out',
  _Filter.checkingOut: 'Checking out',
  _Filter.inactive: 'Inactive',
  _Filter.attention: 'Needs attention',
  _Filter.dueSoon: 'Due soon',
  _Filter.paid: 'Paid',
};

const _sortLabels = {
  _Sort.urgency: 'Urgency',
  _Sort.name: 'Name',
  _Sort.room: 'Room',
  _Sort.dueDay: 'Due day',
};

class TenantsManagementScreen extends StatefulWidget {
  const TenantsManagementScreen({super.key});

  @override
  State<TenantsManagementScreen> createState() =>
      _TenantsManagementScreenState();

  /// Kept for existing callers; see [dialogs.showAddTenantDialog].
  static void showAddTenantDialog(
    BuildContext context, {
    String? preSelectedBuildingId,
    String? preSelectedRoomId,
    String? preSelectedBedId,
    double? preSelectedRentAmount,
  }) =>
      dialogs.showAddTenantDialog(context,
          preSelectedBuildingId: preSelectedBuildingId,
          preSelectedRoomId: preSelectedRoomId,
          preSelectedBedId: preSelectedBedId,
          preSelectedRentAmount: preSelectedRentAmount);
}

class _TenantsManagementScreenState extends State<TenantsManagementScreen> {
  final _search = TextEditingController();
  _Filter _filter = _Filter.all;
  _Sort _sort = _Sort.urgency;

  // Rows are derived once per data change (and per day), not per keystroke.
  ManagementLoaded? _source;
  DateTime? _sourceDay;
  List<_TenantRow> _rows = const [];

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<_TenantRow> _rowsFor(ManagementLoaded state) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (identical(state, _source) && _sourceDay == today) return _rows;
    _source = state;
    _sourceDay = today;
    return _rows = _TenantRow.build(state, now);
  }

  bool _matchesFilter(_TenantRow row, _Filter filter) => switch (filter) {
        _Filter.all => true,
        _Filter.active => row.tenant.active,
        _Filter.checkedOut => row.tenant.isCheckedOut,
        _Filter.checkingOut =>
          row.tenant.active && row.tenant.checkoutDate != null,
        _Filter.inactive =>
          !row.tenant.active && row.tenant.checkoutDate == null,
        _Filter.attention => row.needsAttention,
        _Filter.dueSoon => row.pay == _Pay.dueSoon || row.pay == _Pay.dueToday,
        _Filter.paid => row.pay == _Pay.paid || row.pay == _Pay.overpaid,
      };

  bool _matchesSearch(_TenantRow row, String query, String digits) =>
      query.isEmpty ||
      row.haystack.contains(query) ||
      (digits.length >= 3 && row.phoneDigits.contains(digits));

  int _compare(_TenantRow a, _TenantRow b) {
    final byName = a.tenant.tenantName
        .toLowerCase()
        .compareTo(b.tenant.tenantName.toLowerCase());
    switch (_sort) {
      case _Sort.urgency:
        final rank = (a.pay?.index ?? _Pay.values.length)
            .compareTo(b.pay?.index ?? _Pay.values.length);
        if (rank != 0) return rank;
        if (!a.tenant.active) {
          final recent = (b.tenant.checkoutDate ?? b.tenant.joiningDate)
              .compareTo(a.tenant.checkoutDate ?? a.tenant.joiningDate);
          return recent != 0 ? recent : byName;
        }
        final days = a.daysToDue.compareTo(b.daysToDue);
        return days != 0 ? days : byName;
      case _Sort.name:
        return byName;
      case _Sort.room:
        final room = naturalCompare(
            '${a.building} ${a.room}', '${b.building} ${b.room}');
        return room != 0 ? room : byName;
      case _Sort.dueDay:
        final day = a.tenant.rentDueDay.compareTo(b.tenant.rentDueDay);
        return day != 0 ? day : byName;
    }
  }

  void _resetFilters() => setState(() {
        _search.clear();
        _filter = _Filter.all;
      });

  void _addTenant() => TenantsManagementScreen.showAddTenantDialog(context);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        backgroundColor: _page,
        title: const Text('Tenants'),
        actions: [
          IconButton(
            tooltip: 'Bed bookings',
            icon: const Icon(CupertinoIcons.calendar_badge_plus),
            onPressed: () => context.push('/bookings'),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addTenant,
        backgroundColor: AppTheme.primaryColor,
        foregroundColor: Colors.white,
        icon: const Icon(CupertinoIcons.person_badge_plus),
        label: const Text('Add tenant'),
      ),
      body: SafeArea(
        child: BlocBuilder<ManagementBloc, ManagementState>(
          builder: (context, state) {
            if (state is! ManagementLoaded ||
                (state.isLoading && state.tenants.isEmpty)) {
              return const SkeletonList();
            }
            if (state.error != null && state.tenants.isEmpty) {
              return PageError(
                error: state.error,
                onRetry: () =>
                    context.read<ManagementBloc>().add(const LoadTenants()),
              );
            }

            final rows = _rowsFor(state);
            if (rows.isEmpty) {
              return RefreshIndicator(
                color: AppTheme.primaryColor,
                onRefresh: () => refreshWorkspace(context),
                child: LayoutBuilder(
                  builder: (context, box) => SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: SizedBox(
                      height: box.maxHeight,
                      child: PageEmpty(
                        icon: CupertinoIcons.person_2,
                        title: 'No tenants yet',
                        message:
                            'Add your first tenant to track rent, dues and checkouts here.',
                        actionLabel: 'Add tenant',
                        onAction: _addTenant,
                      ),
                    ),
                  ),
                ),
              );
            }

            final query = _search.text.trim().toLowerCase();
            final digits = query.replaceAll(RegExp(r'\D'), '');
            final searched =
                rows.where((r) => _matchesSearch(r, query, digits)).toList();
            final counts = {
              for (final f in _Filter.values)
                f: searched.where((r) => _matchesFilter(r, f)).length
            };
            final visible = searched
                .where((r) => _matchesFilter(r, _filter))
                .toList()
              ..sort(_compare);
            final active = rows.where((row) => row.tenant.active).toList();
            final listTotal =
                rows.where((r) => _matchesFilter(r, _filter)).length;

            return RefreshIndicator(
              color: AppTheme.primaryColor,
              onRefresh: () => refreshWorkspace(context),
              child: LayoutBuilder(builder: (context, box) {
                final side =
                    math.max(16.0, (box.maxWidth - _maxContentWidth) / 2);
                return CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  keyboardDismissBehavior:
                      ScrollViewKeyboardDismissBehavior.onDrag,
                  slivers: [
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(side, 8, side, 0),
                      sliver: SliverToBoxAdapter(
                        child: _header(active, counts, visible.length,
                            listTotal, rows.length),
                      ),
                    ),
                    if (visible.isEmpty)
                      SliverToBoxAdapter(
                        child: _noMatches(),
                      )
                    else
                      SliverPadding(
                        padding: EdgeInsets.fromLTRB(side, 0, side, 96),
                        sliver: SliverList.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, i) => _TenantCard(
                            key: ValueKey(visible[i].key),
                            row: visible[i],
                            state: state,
                          ),
                        ),
                      ),
                  ],
                );
              }),
            );
          },
        ),
      ),
    );
  }

  Widget _header(List<_TenantRow> active, Map<_Filter, int> counts, int shown,
      int listTotal, int total) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Summary(rows: active, total: total),
        const SizedBox(height: 14),
        TextField(
          controller: _search,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search name, phone, room or building',
            prefixIcon: const Icon(CupertinoIcons.search, size: 20),
            suffixIcon: _search.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear search',
                    icon: const Icon(CupertinoIcons.xmark, size: 18),
                    onPressed: () => setState(_search.clear),
                  ),
            filled: true,
            fillColor: Colors.white,
            contentPadding: const EdgeInsets.symmetric(vertical: 14),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _line)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _line)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _ink, width: 1.5)),
          ),
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [
            for (final f in _Filter.values)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text('${_filterLabels[f]} (${counts[f]})'),
                  selected: _filter == f,
                  onSelected: (_) => setState(() => _filter = f),
                  selectedColor: _ink,
                  backgroundColor: Colors.white,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  labelStyle: TextStyle(
                      fontSize: 13, color: _filter == f ? Colors.white : _ink),
                  shape: const StadiumBorder(),
                  side: const BorderSide(color: _line),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Text(
              shown == listTotal
                  ? '$shown ${shown == 1 ? 'tenant' : 'tenants'}'
                  : '$shown of $listTotal tenants',
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ),
          PopupMenuButton<_Sort>(
            tooltip: 'Sort tenants',
            initialValue: _sort,
            onSelected: (s) => setState(() => _sort = s),
            itemBuilder: (_) => [
              for (final s in _Sort.values)
                CheckedPopupMenuItem(
                    value: s,
                    checked: s == _sort,
                    child: Text(_sortLabels[s]!)),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(CupertinoIcons.arrow_up_arrow_down,
                    size: 14, color: _muted),
                const SizedBox(width: 6),
                Text('Sort: ${_sortLabels[_sort]}',
                    style: const TextStyle(
                        color: _ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w600)),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 4),
      ],
    );
  }

  Widget _noMatches() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 32),
        child: Column(children: [
          const Icon(CupertinoIcons.search, size: 40, color: _muted),
          const SizedBox(height: 16),
          const Text('No matching tenants',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          const Text('Try another search or filter.',
              textAlign: TextAlign.center,
              style: TextStyle(color: _muted, height: 1.5)),
          const SizedBox(height: 8),
          TextButton(
              onPressed: _resetFilters, child: const Text('Reset filters')),
        ]),
      );
}

/// Everything a tenant card needs, computed once per data change.
class _TenantRow {
  final TenantModel tenant;
  final String room, building, bed;
  final double rent, paid;
  final _Pay? pay;
  final int daysToDue;
  final String haystack, phoneDigits;

  _TenantRow({
    required this.tenant,
    required this.room,
    required this.building,
    required this.bed,
    required this.rent,
    required this.paid,
    required this.pay,
    required this.daysToDue,
  })  : haystack = [tenant.tenantName, tenant.phone, room, building, bed]
            .join(' ')
            .toLowerCase(),
        phoneDigits = tenant.phone.replaceAll(RegExp(r'\D'), '');

  String get key => tenant.tenantId ?? '${tenant.tenantName}/${tenant.bedId}';
  double get due => math.max(0, rent - paid);
  bool get needsAttention =>
      pay == _Pay.overdue ||
      pay == _Pay.lateHalf ||
      pay == _Pay.dueToday ||
      pay == _Pay.partial;

  static List<_TenantRow> build(ManagementLoaded state, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final month = DateFormat('yyyy-MM').format(now);
    final lastDay = DateTime(now.year, now.month + 1, 0).day;

    final rooms = {for (final r in state.rooms) r.roomId: r};
    final buildings = {
      for (final b in state.buildings) b.buildingId: b.buildingName
    };
    final bedsByRoom = <String, List<BedModel>>{};
    final beds = <String?, BedModel>{};
    for (final bed in state.beds) {
      bedsByRoom.putIfAbsent(bed.roomId, () => []).add(bed);
      beds[bed.bedId] = bed;
    }
    final paidThisMonth = <String, double>{};
    for (final p in state.payments) {
      if (p.paymentMonth != month) continue;
      // A discount given with a payment settles rent like money does.
      paidThisMonth[p.tenantId] = (paidThisMonth[p.tenantId] ?? 0) + p.settled;
    }

    // A returning customer is one tenant: show only their current stay.
    return currentStays(state.tenants).map((t) {
      final room = rooms[t.roomId];
      final bed = beds[t.bedId];
      final rent = t.active ? BillingSnapshot.rentForMonth(t, now) : 0.0;
      final paid = t.active ? paidThisMonth[t.tenantId] ?? 0 : 0.0;
      final dueDate =
          DateTime(now.year, now.month, t.rentDueDay.clamp(1, lastDay));
      final days = dueDate.difference(today).inDays;
      final _Pay? pay;
      if (!t.active) {
        pay = null;
      } else if (rent < 0.005) {
        pay = _Pay.noRent;
      } else if (paid - rent > 0.005) {
        pay = _Pay.overpaid;
      } else if (rent - paid < 0.005) {
        pay = _Pay.paid;
      } else if (paid > 0) {
        pay = days < 0 ? _Pay.lateHalf : _Pay.partial;
      } else if (days < 0) {
        pay = _Pay.overdue;
      } else if (days == 0) {
        pay = _Pay.dueToday;
      } else if (days <= 3) {
        pay = _Pay.dueSoon;
      } else {
        pay = _Pay.upcoming;
      }
      return _TenantRow(
        tenant: t,
        room: room?.displayName(state.rooms) ??
            (t.active ? 'Room ${t.roomId}' : 'Room unavailable'),
        building: buildings[t.buildingId] ?? '',
        bed: room != null && bed != null
            ? bedLabel(room, bed, bedsByRoom[room.roomId] ?? const [])
            : '',
        rent: rent,
        paid: paid,
        pay: pay,
        daysToDue: days,
      );
    }).toList();
  }
}

class _Summary extends StatelessWidget {
  final List<_TenantRow> rows;

  /// Every tenant on record, including those who checked out.
  final int total;
  const _Summary({required this.rows, required this.total});

  @override
  Widget build(BuildContext context) {
    final expected = rows.fold<double>(0, (s, r) => s + r.rent);
    final collected =
        rows.fold<double>(0, (s, r) => s + math.min(r.paid, r.rent));
    final late =
        rows.where((r) => r.pay == _Pay.overdue || r.pay == _Pay.lateHalf);
    final lateAmount = late.fold<double>(0, (s, r) => s + r.due);
    final progress =
        expected <= 0 ? 1.0 : (collected / expected).clamp(0.0, 1.0);

    Widget tile({required Widget child, int flex = 1}) => Expanded(
          flex: flex,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _line)),
            child: child,
          ),
        );
    Widget figure(String value, String label, Color color) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: TextStyle(
                      color: color, fontSize: 20, fontWeight: FontWeight.w700)),
            ),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _muted, fontSize: 12)),
          ],
        );

    return IntrinsicHeight(
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        tile(
          child: Column(
            key: const ValueKey('tenant-counts'),
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              figure('${rows.length}', 'Active', _ink),
              const Spacer(),
              const SizedBox(height: 6),
              Text('$total total',
                  key: const ValueKey('tenants-total'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: _ink, fontSize: 12, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
        const SizedBox(width: 10),
        tile(
          flex: 2,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              figure(_aed(collected), 'Collected of ${_aed(expected)}',
                  AppTheme.successColor),
              const Spacer(),
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 5,
                  color: AppTheme.successColor,
                  backgroundColor: const Color(0xFFEDEDED),
                  semanticsLabel: 'Rent collected this month',
                  semanticsValue: '${(progress * 100).round()}%',
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        tile(
          child: figure(
            '${late.length}',
            late.isEmpty ? 'Overdue' : 'Overdue · ${_aed(lateAmount)}',
            late.isEmpty ? _ink : AppTheme.errorColor,
          ),
        ),
      ]),
    );
  }
}

class _TenantCard extends StatelessWidget {
  final _TenantRow row;
  final ManagementLoaded state;
  const _TenantCard({super.key, required this.row, required this.state});

  TenantModel get tenant => row.tenant;

  void _openDetails(BuildContext context) => context.push(
      '/tenants/${Uri.encodeComponent(tenant.tenantId ?? '')}/rent-balance');

  void _checkInAgain(BuildContext context) =>
      dialogs.showAddTenantDialog(context, returningTenant: tenant);

  Future<void> _call(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final ok = await launchUrl(Uri(scheme: 'tel', path: tenant.phone))
        .catchError((_) => false);
    if (!ok) {
      messenger.showSnackBar(
          SnackBar(content: Text('Could not start a call to ${tenant.phone}')));
    }
  }

  void _onMenu(BuildContext context, String value) {
    switch (value) {
      case 'call':
        _call(context);
      case 'whatsapp':
        openTenantWhatsApp(context, tenant);
      case 'transfer':
        showTenantTransfer(context, tenant);
      case 'share':
        openTenantSharing(context, tenant);
      case 'edit':
        dialogs.showEditTenantDialog(context, tenant);
      case 'checkout':
        dialogs.showCheckoutDialog(context, tenant, state.payments);
      case 'delete':
        dialogs.showDeleteTenantDialog(context, tenant);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = _stayStatus(tenant);
    final payment = _paymentStatus(row);
    final hasPhone = tenant.phone.trim().isNotEmpty;
    final hasDetails = tenant.tenantId?.isNotEmpty == true;
    final place = [
      row.room,
      if (row.building.isNotEmpty) row.building,
      if (row.bed.isNotEmpty) row.bed,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Material(
        color: Colors.white,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: _line)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: hasDetails ? () => _openDetails(context) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 14, 4, 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _Avatar(
                        name: tenant.tenantName,
                        color: payment?.color ?? status.color),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tenant.tenantName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: _ink,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(tenant.active ? place : 'Last stay · $place',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  const TextStyle(color: _muted, fontSize: 13)),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _Pill(
                                  icon: status.icon,
                                  label: status.label,
                                  color: status.color),
                              if (payment != null)
                                _Pill(
                                  icon: payment.icon,
                                  label: payment.label,
                                  color: payment.color,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    if (tenant.active || tenant.isCheckedOut || hasPhone)
                      _menu(context, hasPhone),
                  ],
                ),
              ),
              if (tenant.active)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: Row(children: [
                    _Fact(label: 'Rent', value: _aed(tenant.rentAmount)),
                    _Fact(
                        label: 'Due on',
                        value: '${_ordinal(tenant.rentDueDay)} monthly'),
                    _Fact(label: 'Advance', value: _aed(tenant.advanceAmount)),
                  ]),
                )
              else if (hasPhone)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                  child: Text(tenant.phone,
                      style: const TextStyle(color: _muted, fontSize: 13)),
                ),
              const Divider(height: 1, color: _line),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Row(children: [
                  if (tenant.active && hasPhone) ...[
                    _Action(
                        icon: CupertinoIcons.phone,
                        label: 'Call',
                        onTap: () => _call(context)),
                    _Action(
                        icon: CupertinoIcons.chat_bubble_2,
                        label: 'WhatsApp',
                        color: _whatsApp,
                        onTap: () => openTenantWhatsApp(context, tenant)),
                  ],
                  if (hasDetails)
                    _Action(
                        icon: CupertinoIcons.doc_text_search,
                        label: 'Details',
                        color: AppTheme.secondaryColor,
                        onTap: () => _openDetails(context)),
                  if (!tenant.active)
                    _Action(
                        icon: CupertinoIcons.person_badge_plus,
                        label: 'Check in again',
                        color: AppTheme.primaryColor,
                        onTap: () => _checkInAgain(context)),
                ]),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _menu(BuildContext context, bool hasPhone) {
    PopupMenuItem<String> item(String value, IconData icon, String label,
            [Color color = _ink]) =>
        PopupMenuItem(
          value: value,
          child: Row(children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(width: 12),
            Text(label, style: TextStyle(color: color == _ink ? _ink : color)),
          ]),
        );
    return PopupMenuButton<String>(
      tooltip: 'More actions for ${tenant.tenantName}',
      icon: const Icon(CupertinoIcons.ellipsis_vertical, size: 20, color: _ink),
      onSelected: (value) => _onMenu(context, value),
      itemBuilder: (_) => [
        if (tenant.active) ...[
          item('edit', CupertinoIcons.pencil, 'Edit tenant'),
          item('transfer', CupertinoIcons.arrow_right_arrow_left,
              'Transfer to another bed'),
        ],
        if (!tenant.active && hasPhone) ...[
          item('call', CupertinoIcons.phone, 'Call'),
          item('whatsapp', CupertinoIcons.chat_bubble_2, 'WhatsApp'),
        ],
        if (tenant.active || tenant.isCheckedOut)
          item('share', CupertinoIcons.doc_text, 'Invoice & receipts'),
        if (tenant.active) ...[
          const PopupMenuDivider(),
          item('checkout', CupertinoIcons.square_arrow_right, 'Check out',
              const Color(0xFFB7791F)),
          item('delete', CupertinoIcons.trash, 'Delete tenant',
              AppTheme.errorColor),
        ],
      ],
    );
  }
}

class _StatusView {
  final String label;
  final IconData icon;
  final Color color;
  const _StatusView(this.label, this.icon, this.color);
}

_StatusView _stayStatus(TenantModel tenant) {
  final date = tenant.checkoutDate;
  if (date == null) {
    return tenant.active
        ? const _StatusView('Active', CupertinoIcons.person, _ink)
        : const _StatusView('Inactive', CupertinoIcons.person, _muted);
  }
  final day = DateFormat('d MMM yyyy').format(date);
  if (tenant.isCheckedOut) {
    return _StatusView(
        'Checked out · $day', CupertinoIcons.square_arrow_right, _muted);
  }
  final scheduled = date.isAfter(DateUtils.dateOnly(DateTime.now()));
  return _StatusView(
      '${scheduled ? 'Checkout scheduled' : 'Checkout due'} · $day',
      CupertinoIcons.square_arrow_right,
      const Color(0xFFB7791F));
}

_StatusView? _paymentStatus(_TenantRow row) {
  switch (row.pay) {
    case null:
      return null;
    case _Pay.overdue:
      final late = -row.daysToDue;
      return _StatusView('Overdue ${late}d · ${_aed(row.due)}',
          CupertinoIcons.exclamationmark_circle_fill, AppTheme.errorColor);
    case _Pay.lateHalf:
      return _StatusView('Partly paid · ${_aed(row.due)} overdue',
          CupertinoIcons.exclamationmark_circle_fill, AppTheme.errorColor);
    case _Pay.dueToday:
      return _StatusView('Due today · ${_aed(row.due)}',
          CupertinoIcons.clock_fill, const Color(0xFFB7791F));
    case _Pay.partial:
      return _StatusView('Partly paid · ${_aed(row.due)} left',
          CupertinoIcons.circle_lefthalf_fill, const Color(0xFFB7791F));
    case _Pay.dueSoon:
      return _StatusView(
          'Due in ${row.daysToDue} day${row.daysToDue == 1 ? '' : 's'}',
          CupertinoIcons.clock,
          const Color(0xFFB7791F));
    case _Pay.upcoming:
      return _StatusView(
          'Due in ${row.daysToDue} days', CupertinoIcons.clock, _muted);
    case _Pay.noRent:
      return const _StatusView(
          'No rent this month', CupertinoIcons.minus_circle, _muted);
    case _Pay.paid:
      return const _StatusView('Paid this month',
          CupertinoIcons.checkmark_circle_fill, AppTheme.successColor);
    case _Pay.overpaid:
      return _StatusView('Paid · ${_aed(row.paid - row.rent)} credit',
          CupertinoIcons.checkmark_circle_fill, AppTheme.successColor);
  }
}

class _Avatar extends StatelessWidget {
  final String name;
  final Color color;
  const _Avatar({required this.name, required this.color});

  @override
  Widget build(BuildContext context) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    final initials = parts.isEmpty
        ? '?'
        : (parts.first[0] + (parts.length > 1 ? parts.last[0] : ''))
            .toUpperCase();
    return Container(
      width: 44,
      height: 44,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color.withValues(alpha: .10),
        shape: BoxShape.circle,
        border: Border.all(color: color.withValues(alpha: .35), width: 1.5),
      ),
      child: Text(initials,
          style: TextStyle(
              color: color == _muted ? _ink : color,
              fontWeight: FontWeight.w700,
              fontSize: 15)),
    );
  }
}

class _Pill extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  const _Pill({required this.icon, required this.label, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .09),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: color, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
      );
}

class _Fact extends StatelessWidget {
  final String label, value;
  const _Fact({required this.label, required this.value});

  @override
  Widget build(BuildContext context) => Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: const TextStyle(color: _muted, fontSize: 11)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: _ink, fontSize: 14, fontWeight: FontWeight.w600)),
          ],
        ),
      );
}

class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  const _Action(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.color = _ink});

  @override
  Widget build(BuildContext context) => Expanded(
        child: TextButton.icon(
          onPressed: onTap,
          icon: Icon(icon, size: 18),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
          style: TextButton.styleFrom(
            foregroundColor: color,
            minimumSize: const Size(0, 44),
            textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none),
          ),
        ),
      );
}

String _ordinal(int n) {
  if (n % 100 >= 11 && n % 100 <= 13) return '${n}th';
  return '$n${switch (n % 10) { 1 => 'st', 2 => 'nd', 3 => 'rd', _ => 'th' }}';
}
