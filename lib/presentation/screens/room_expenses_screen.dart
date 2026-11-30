import '../widgets/room_edit_sheet.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../data/models/expense_model.dart';
import '../../../data/models/room_model.dart';
import '../../../data/models/property_financials.dart';
import '../../../presentation/blocs/management/management_bloc.dart';
import '../../../presentation/theme/app_theme.dart';
import '../widgets/add_expense_form.dart';
import '../widgets/page_status.dart';

class RoomExpensesScreen extends StatefulWidget {
  final RoomModel room;

  const RoomExpensesScreen({super.key, required this.room});

  @override
  State<RoomExpensesScreen> createState() => _RoomExpensesScreenState();
}

class _RoomExpensesScreenState extends State<RoomExpensesScreen> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        title: BlocBuilder<ManagementBloc, ManagementState>(
          builder: (context, state) {
            final rooms =
                state is ManagementLoaded ? state.rooms : <RoomModel>[];
            final room = rooms
                    .where((room) => room.roomId == widget.room.roomId)
                    .firstOrNull ??
                widget.room;
            return Text('Income & expenses - ${room.displayName(rooms)}',
                overflow: TextOverflow.ellipsis);
          },
        ),
        elevation: 0,
        backgroundColor: Colors.white,
        actions: [
          IconButton(
            icon: Icon(
              CupertinoIcons.square_pencil,
              size: 30,
            ),
            onPressed: () {
              final state = context.read<ManagementBloc>().state;
              final room = state is ManagementLoaded
                  ? state.rooms
                          .where((room) => room.roomId == widget.room.roomId)
                          .firstOrNull ??
                      widget.room
                  : widget.room;
              showRoomEditSheet(context, room,
                  onDelete: () => _showDeleteConfirmation(context, room));
            },
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () =>
            showAddExpenseForm(context, roomId: widget.room.roomId),
        icon: const Icon(CupertinoIcons.plus),
        label: const Text('Add Expense'),
      ),
      body: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          if (state is ManagementLoaded) {
            final report = PropertyFinancials(
                rooms: state.rooms,
                tenants: state.tenants,
                bookings: state.bookings,
                payments: state.payments,
                expenses: state.expenses);
            final roomIds = report.roomIds(roomId: widget.room.roomId);
            // Parent room totals include each subroom exactly once.
            final expenses = state.expenses
                .where((e) => roomIds.contains(e.roomId))
                .toList()
              ..sort((a, b) => b.date.compareTo(a.date));

            // Income (payments) for tenants in this room
            final tenants =
                state.tenants.where((t) => roomIds.contains(t.roomId)).toList();
            final tenantIds = tenants.map((t) => t.tenantId).toSet();
            final payments = state.payments
                .where((p) => tenantIds.contains(p.tenantId))
                .toList();

            final totalIncome =
                payments.fold<double>(0, (sum, p) => sum + p.amount);
            final totalExpenses =
                expenses.fold<double>(0, (sum, e) => sum + e.amount);

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: _buildFinancialSummary(totalIncome, totalExpenses),
                ),
                SliverToBoxAdapter(
                    child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Text(
                      widget.room.isSubroom
                          ? 'This subroom only · All time'
                          : 'Includes this room and all its subrooms · All time. New expenses are added to this room.',
                      style: const TextStyle(
                          color: AppTheme.secondaryTextColor, fontSize: 12)),
                )),
                if (expenses.isEmpty)
                  SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            CupertinoIcons.doc_text,
                            size: 80,
                            color: Colors.grey.shade300,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No expenses recorded',
                            style: TextStyle(
                              fontSize: 18,
                              color: Colors.grey.shade500,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final expense = expenses[index];
                          final source = state.rooms
                              .where((r) => r.roomId == expense.roomId)
                              .firstOrNull;
                          return _buildExpenseCard(expense,
                              roomName: source?.displayName(state.rooms));
                        },
                        childCount: expenses.length,
                      ),
                    ),
                  ),
                const SliverToBoxAdapter(child: SizedBox(height: 100)),
              ],
            );
          }
          return const SkeletonDashboard();
        },
      ),
    );
  }

  Widget _buildFinancialSummary(double income, double expenses) {
    final profit = income - expenses;
    final isPositive = profit >= 0;

    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.grey.shade100),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.02),
            blurRadius: 20,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Net Balance',
                    style: TextStyle(
                      color: Colors.grey.shade500,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'د.إ${profit.toStringAsFixed(0)}',
                    style: TextStyle(
                      fontSize: 32,
                      fontWeight: FontWeight.bold,
                      color: isPositive
                          ? Colors.green.shade600
                          : Colors.red.shade600,
                    ),
                  ),
                ],
              ),
              _buildSimpleDoughnut(income, expenses),
            ],
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              _buildSummaryItem(
                'Income',
                income,
                Colors.blue.shade600,
                CupertinoIcons.arrow_down,
              ),
              const SizedBox(width: 16),
              _buildSummaryItem(
                'Expenses',
                expenses,
                Colors.orange.shade600,
                CupertinoIcons.arrow_up,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSimpleDoughnut(double income, double expenses) {
    final total = income + expenses;

    return Container(
      width: 60,
      height: 60,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.grey.shade100, width: 8),
      ),
      child: CircularProgressIndicator(
        value: total > 0 ? income / total : 0.5,
        strokeWidth: 8,
        backgroundColor: Colors.orange.shade400,
        color: Colors.blue.shade400,
      ),
    );
  }

  Widget _buildSummaryItem(
      String label, double amount, Color color, IconData icon) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 14, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'د.إ${amount.toStringAsFixed(0)}',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.grey.shade800,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpenseCard(ExpenseModel expense, {String? roomName}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onLongPress: () => _confirmDelete(context, expense.id!),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _getTypeColor(expense.expenseType)
                          .withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      _getIconForType(expense.expenseType),
                      color: _getTypeColor(expense.expenseType),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          expense.displayName,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 14,
                            letterSpacing: 0.5,
                            color: Colors.black87,
                          ),
                        ),
                        if (roomName != null)
                          Text(roomName,
                              style: const TextStyle(
                                  color: AppTheme.secondaryTextColor,
                                  fontSize: 12)),
                        const SizedBox(height: 4),
                        Text(
                          '${expense.categoryName} · ${DateFormat('MMM d, yyyy').format(expense.date)}',
                          style: TextStyle(
                            color: Colors.grey.shade600,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'د.إ${expense.amount.toStringAsFixed(0)}',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: Colors.redAccent,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(CupertinoIcons.trash,
                            size: 20, color: Colors.grey),
                        onPressed: () => _confirmDelete(context, expense.id!),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _getTypeColor(ExpenseType type) {
    switch (type) {
      case ExpenseType.rent:
        return Colors.blue;
      case ExpenseType.sewa:
        return Colors.orange;
      case ExpenseType.maintenance:
        return Colors.purple;
      case ExpenseType.internet:
        return Colors.indigo;
      case ExpenseType.cleaning:
        return Colors.green;
      case ExpenseType.refund:
        return Colors.red;
      case ExpenseType.other:
        return Colors.blueGrey;
    }
  }

  IconData _getIconForType(ExpenseType type) {
    switch (type) {
      case ExpenseType.rent:
        return CupertinoIcons.house;
      case ExpenseType.sewa:
        return CupertinoIcons.lightbulb;
      case ExpenseType.maintenance:
        return CupertinoIcons.hammer;
      case ExpenseType.internet:
        return CupertinoIcons.wifi;
      case ExpenseType.cleaning:
        return CupertinoIcons.paintbrush;
      case ExpenseType.refund:
        return CupertinoIcons.arrow_uturn_left;
      case ExpenseType.other:
        return CupertinoIcons.gear;
    }
  }

  void _confirmDelete(BuildContext context, String expenseId) {
    final managementBloc = context.read<ManagementBloc>();
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => BlocProvider.value(
        value: managementBloc,
        child: Container(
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
              const Text(
                'Delete Expense',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: Colors.redAccent,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Are you sure you want to remove this expense record? This action cannot be undone.',
                style: TextStyle(
                  fontSize: 16,
                  color: Colors.black54,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 32),
              ElevatedButton(
                onPressed: () {
                  managementBloc.add(DeleteExpense(expenseId));
                  Navigator.pop(context);
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.redAccent,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text('Delete Expense'),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: () => Navigator.pop(context),
                style: OutlinedButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  side: const BorderSide(color: Colors.grey),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  void _showDeleteConfirmation(BuildContext context, RoomModel room) {
    final managementBloc = context.read<ManagementBloc>();
    final state = managementBloc.state;
    if (state is ManagementLoaded &&
        state.rooms.any((child) => child.parentRoomId == room.roomId)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Remove the subrooms before deleting this room.')));
      return;
    }
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => Container(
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
            const Text(
              'Delete Room?',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppTheme.errorColor,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Are you sure you want to delete Room ${room.roomNumber}? This action cannot be undone.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.secondaryTextColor,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 32),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: ElevatedButton(
                    onPressed: () {
                      if (room.roomId != null) {
                        managementBloc.add(DeleteRoom(room.roomId!));
                      }
                      Navigator.pop(context);
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.errorColor,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    child: const Text(
                      'Delete',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }
}
