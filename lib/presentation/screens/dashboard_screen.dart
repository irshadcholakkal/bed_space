import 'dart:math' as math;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../data/models/month_financials.dart';
import '../blocs/dashboard/dashboard_bloc.dart';
import '../theme/app_theme.dart';
import '../widgets/add_expense_form.dart';
import '../widgets/booking_dialog.dart';
import '../widgets/form_sheet.dart' show formatMoney;
import '../widgets/page_status.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/reminders.dart';
import 'tenants_management_screen.dart';

const _page = Color(0xFFF7F7F5);
const _line = Color(0xFFEBEBEB);
const _ink = AppTheme.textColor;
const _muted = AppTheme.secondaryTextColor;
const _warn = Color(0xFFE07B00);

/// Home: what needs doing today, this month's rent, and how full you are.
class DashboardScreen extends StatelessWidget {
  /// Replaceable in tests.
  final DateTime Function() clock;
  const DashboardScreen({super.key, this.clock = DateTime.now});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        backgroundColor: _page,
        scrolledUnderElevation: 0,
        title: const Text('Dashboard'),
        actions: [
          const NotificationBell(),
          IconButton(
              tooltip: 'Bed bookings',
              icon: const Icon(CupertinoIcons.calendar),
              onPressed: () => context.push('/bookings')),
          const SizedBox(width: 4),
        ],
      ),
      body: BlocBuilder<DashboardBloc, DashboardState>(
        builder: (context, state) {
          if (state is DashboardError) {
            return PageError(
              error: state.message,
              onRetry: () => context
                  .read<DashboardBloc>()
                  .add(const DashboardLoadRequested()),
            );
          }
          if (state is! DashboardLoaded) return const SkeletonDashboard();
          return RefreshIndicator(
            onRefresh: () => refreshWorkspace(context),
            child: LayoutBuilder(builder: (context, box) {
              final wide = box.maxWidth >= 900;
              final side = math.max(16.0, (box.maxWidth - 1100) / 2);
              final today = _Today(state: state);
              final rent = _RentCard(state: state, now: clock());
              final beds = _OccupancyCard(state: state);
              final money = _MoneyCard(state: state);
              final portfolio = _Portfolio(state: state);
              return ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: EdgeInsets.fromLTRB(side, 4, side, 32),
                children: [
                  _Greeting(now: clock()),
                  const SizedBox(height: 16),
                  const _QuickActions(),
                  const SizedBox(height: 20),
                  if (wide)
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                              flex: 3,
                              child: Column(children: [
                                rent,
                                const SizedBox(height: 16),
                                today,
                              ])),
                          const SizedBox(width: 16),
                          Expanded(
                              flex: 2,
                              child: Column(children: [
                                beds,
                                const SizedBox(height: 16),
                                money,
                                const SizedBox(height: 16),
                                portfolio,
                              ])),
                        ])
                  else ...[
                    rent,
                    const SizedBox(height: 16),
                    today,
                    const SizedBox(height: 16),
                    beds,
                    const SizedBox(height: 16),
                    money,
                    const SizedBox(height: 16),
                    portfolio,
                  ],
                ],
              );
            }),
          );
        },
      ),
    );
  }
}

class _Greeting extends StatelessWidget {
  final DateTime now;
  const _Greeting({required this.now});

  @override
  Widget build(BuildContext context) {
    final hello = now.hour < 12
        ? 'Good morning'
        : now.hour < 17
            ? 'Good afternoon'
            : 'Good evening';
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(hello,
          style: const TextStyle(
              fontFamily: 'HedvigLetters', fontSize: 28, color: _ink)),
      const SizedBox(height: 2),
      Text(DateFormat('EEEE, d MMMM').format(now),
          style: const TextStyle(color: _muted)),
    ]);
  }
}

/// White rounded card with an optional title row.
class _Card extends StatelessWidget {
  final String? title;
  final String? action;
  final VoidCallback? onAction;
  final Widget child;
  final EdgeInsets padding;
  const _Card({
    this.title,
    this.action,
    this.onAction,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _line)),
        padding: padding,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (title != null) ...[
            Row(children: [
              Expanded(
                child: Text(title!,
                    style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: _ink)),
              ),
              if (action != null)
                TextButton(
                  style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8)),
                  onPressed: onAction,
                  child: Text(action!),
                ),
            ]),
            const SizedBox(height: 8),
          ],
          child,
        ]),
      );
}

/// Add tenant, book a bed, add expense: the three things done most.
class _QuickActions extends StatelessWidget {
  const _QuickActions();

  @override
  Widget build(BuildContext context) {
    Widget action(IconData icon, String label, VoidCallback onTap,
            {bool primary = false}) =>
        Expanded(
          child: Material(
            color: primary ? AppTheme.primaryColor : Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side:
                    BorderSide(color: primary ? AppTheme.primaryColor : _line)),
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: onTap,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(children: [
                  Icon(icon, size: 20, color: primary ? Colors.white : _ink),
                  const SizedBox(height: 4),
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: primary ? Colors.white : _ink)),
                ]),
              ),
            ),
          ),
        );
    return Row(children: [
      action(CupertinoIcons.person_badge_plus, 'Add tenant',
          () => TenantsManagementScreen.showAddTenantDialog(context),
          primary: true),
      const SizedBox(width: 10),
      action(CupertinoIcons.calendar_badge_plus, 'Book a bed',
          () => showBookingDialog(context)),
      const SizedBox(width: 10),
      action(CupertinoIcons.minus_circle, 'Add expense',
          () => showAddExpenseForm(context)),
    ]);
  }
}

/// This month's rent: how much is in, how much is left.
class _RentCard extends StatelessWidget {
  final DashboardLoaded state;
  final DateTime now;
  const _RentCard({required this.state, required this.now});

  @override
  Widget build(BuildContext context) {
    final m = state.month;
    final collected = m?.collected ?? state.rentCollected;
    final expected = m?.expected ?? 0;
    final outstanding = m?.outstanding ?? 0;
    final progress = m?.progress ?? 0;
    final paid = m?.withStatus(PaymentStatus.paid).length ?? 0;
    final tenants = m?.tenants.length ?? 0;
    return _Card(
      title: '${DateFormat('MMMM').format(now)} rent',
      action: 'Financials',
      onAction: () => context.go('/financials'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, children: [
          Text(formatMoney(collected),
              key: const ValueKey('dashboard-collected'),
              style: const TextStyle(
                  fontSize: 30, fontWeight: FontWeight.w700, color: _ink)),
          if (expected > 0)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('of ${formatMoney(expected)}',
                  style: const TextStyle(color: _muted)),
            ),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: progress,
            minHeight: 8,
            color: AppTheme.successColor,
            backgroundColor: const Color(0xFFF0F0F0),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: Text(
                tenants == 0
                    ? 'No rent due this month'
                    : '$paid of $tenants tenants paid',
                style: const TextStyle(color: _muted, fontSize: 13)),
          ),
          if (outstanding > 0)
            Flexible(
              child: Text('${formatMoney(outstanding)} left',
                  key: const ValueKey('dashboard-outstanding'),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.errorColor)),
            ),
        ]),
      ]),
    );
  }
}

/// What needs doing: overdue rent, rent due this week, people leaving and
/// arriving soon. Each row opens the right place.
class _Today extends StatelessWidget {
  final DashboardLoaded state;
  const _Today({required this.state});

  @override
  Widget build(BuildContext context) {
    final overdue = state.overdue;
    final due = state.dueThisWeek;
    final leaving = state.leavingSoon;
    final arriving = state.arrivingSoon;
    String names(Iterable<String> all) {
      final list = all.toList();
      if (list.length <= 2) return list.join(', ');
      return '${list.take(2).join(', ')} +${list.length - 2} more';
    }

    final day = DateFormat('d MMM');
    final rows = <Widget>[
      if (overdue.isNotEmpty)
        _TodoRow(
          key: const ValueKey('todo-overdue'),
          icon: CupertinoIcons.exclamationmark_circle,
          color: AppTheme.errorColor,
          title: '${overdue.length} overdue · '
              '${formatMoney(overdue.fold(0.0, (s, t) => s + t.balance))}',
          subtitle: names(overdue.map((t) => t.tenant.tenantName)),
          onTap: () => context.go('/financials'),
        ),
      if (due.isNotEmpty)
        _TodoRow(
          key: const ValueKey('todo-due'),
          icon: CupertinoIcons.clock,
          color: _warn,
          title: '${due.length} due this week · '
              '${formatMoney(due.fold(0.0, (s, t) => s + t.balance))}',
          subtitle: names(due
              .map((t) => '${t.tenant.tenantName} (${day.format(t.dueDate)})')),
          onTap: () => context.go('/financials'),
        ),
      if (leaving.isNotEmpty)
        _TodoRow(
          key: const ValueKey('todo-leaving'),
          icon: CupertinoIcons.square_arrow_right,
          color: AppTheme.secondaryColor,
          title: '${leaving.length} checking out soon',
          subtitle: names(leaving
              .map((t) => '${t.tenantName} (${day.format(t.checkoutDate!)})')),
          onTap: () => context.push('/tenants'),
        ),
      if (arriving.isNotEmpty)
        _TodoRow(
          key: const ValueKey('todo-arriving'),
          icon: CupertinoIcons.square_arrow_left,
          color: AppTheme.primaryColor,
          title: '${arriving.length} moving in soon',
          subtitle: names(arriving
              .map((b) => '${b.tenantName} (${day.format(b.moveInDate)})')),
          onTap: () => context.push('/bookings'),
        ),
    ];
    return _Card(
      title: 'To do',
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: rows.isEmpty
          ? const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Row(children: [
                Icon(CupertinoIcons.checkmark_seal,
                    color: AppTheme.successColor, size: 20),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                      'All caught up. Nothing overdue or due this week.',
                      key: ValueKey('todo-clear'),
                      style: TextStyle(color: _ink)),
                ),
              ]),
            )
          : Column(children: [
              for (var i = 0; i < rows.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: _line),
                rows[i],
              ],
            ]),
    );
  }
}

class _TodoRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title, subtitle;
  final VoidCallback onTap;
  const _TodoRow({
    super.key,
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(children: [
            CircleAvatar(
              radius: 18,
              backgroundColor: color.withValues(alpha: .1),
              child: Icon(icon, size: 18, color: color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w600, color: _ink)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _muted)),
                  ]),
            ),
            const Icon(CupertinoIcons.chevron_right, size: 14, color: _muted),
          ]),
        ),
      );
}

/// How full you are: occupied, booked and free beds in one bar.
class _OccupancyCard extends StatelessWidget {
  final DashboardLoaded state;
  const _OccupancyCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final total = state.totalBeds;
    final occupied = state.occupiedBeds;
    final booked = state.reservedBeds;
    final free = state.vacantBeds;
    final rate = total == 0 ? 0 : (occupied / total * 100).round();
    final parts = [
      (occupied, AppTheme.successColor, 'Occupied'),
      (booked, AppTheme.secondaryColor, 'Booked'),
      (free, const Color(0xFFD6D6D6), 'Free'),
    ];
    return _Card(
      title: 'Occupancy',
      action: 'Rooms',
      onAction: () => context.go('/rooms'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(crossAxisAlignment: WrapCrossAlignment.end, spacing: 8, children: [
          Text('$rate%',
              key: const ValueKey('dashboard-occupancy'),
              style: const TextStyle(
                  fontSize: 30, fontWeight: FontWeight.w700, color: _ink)),
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text('$occupied of $total beds',
                style: const TextStyle(color: _muted)),
          ),
        ]),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            height: 8,
            child: total == 0
                ? Container(color: const Color(0xFFF0F0F0))
                : Row(children: [
                    for (final (count, color, _) in parts)
                      if (count > 0)
                        Expanded(flex: count, child: Container(color: color)),
                  ]),
          ),
        ),
        const SizedBox(height: 10),
        Wrap(spacing: 14, runSpacing: 6, children: [
          for (final (count, color, label) in parts)
            Row(mainAxisSize: MainAxisSize.min, children: [
              Container(
                  width: 8,
                  height: 8,
                  decoration:
                      BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Text('$count ${label.toLowerCase()}',
                  style: const TextStyle(fontSize: 12, color: _muted)),
            ]),
        ]),
        if (free > 0) ...[
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => context.go('/rooms?filter=available'),
            icon: const Icon(CupertinoIcons.bed_double, size: 18),
            label: Text(
                'See $free free ${free == 1 ? 'bed' : 'beds'} in ${state.availableRooms} ${state.availableRooms == 1 ? 'room' : 'rooms'}'),
          ),
        ],
      ]),
    );
  }
}

/// Money in and out this month.
class _MoneyCard extends StatelessWidget {
  final DashboardLoaded state;
  const _MoneyCard({required this.state});

  @override
  Widget build(BuildContext context) {
    final m = state.month;
    final income = m?.collected ?? state.rentCollected;
    final out = m == null ? state.totalExpenses : m.expenses + m.refunds;
    final profit = m?.profit ?? state.profit;
    Widget figure(String label, String value, Color color, Key key) => Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  key: key,
                  style: TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700, color: color)),
            ),
          ]),
        );
    return _Card(
      title: 'This month',
      child: Row(children: [
        figure('Money in', formatMoney(income), AppTheme.successColor,
            const ValueKey('dashboard-income')),
        figure(
            'Spent', formatMoney(out), _ink, const ValueKey('dashboard-spent')),
        figure(
            profit >= 0 ? 'Profit' : 'Loss',
            formatMoney(profit.abs()),
            profit >= 0 ? _ink : AppTheme.errorColor,
            const ValueKey('dashboard-profit')),
      ]),
    );
  }
}

/// Buildings, rooms and tenants, each opening its page.
class _Portfolio extends StatelessWidget {
  final DashboardLoaded state;
  const _Portfolio({required this.state});

  @override
  Widget build(BuildContext context) {
    Widget tile(
            IconData icon, String value, String label, VoidCallback onTap) =>
        InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(children: [
              Icon(icon, size: 20, color: _muted),
              const SizedBox(width: 12),
              Expanded(
                  child: Text(label,
                      style: const TextStyle(
                          fontWeight: FontWeight.w500, color: _ink))),
              Text(value,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: _ink)),
              const SizedBox(width: 6),
              const Icon(CupertinoIcons.chevron_right, size: 14, color: _muted),
            ]),
          ),
        );
    return _Card(
      title: 'Your property',
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Column(children: [
        tile(CupertinoIcons.building_2_fill, '${state.totalBuildings}',
            'Buildings', () => context.push('/buildings')),
        const Divider(height: 1, color: _line),
        tile(CupertinoIcons.rectangle_split_3x1, '${state.totalRooms}', 'Rooms',
            () => context.go('/rooms')),
        const Divider(height: 1, color: _line),
        tile(CupertinoIcons.person_2, '${state.activeTenants}', 'Tenants',
            () => context.push('/tenants')),
        const Divider(height: 1, color: _line),
        tile(CupertinoIcons.chart_bar, '', 'Reports',
            () => context.push('/reports')),
      ]),
    );
  }
}
