import 'package:flutter/cupertino.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../../data/models/payment_model.dart';
import '../theme/app_theme.dart';
import '../widgets/sharing_actions.dart';
import '../widgets/tenant_transfer_dialog.dart';
import '../../data/models/billing_snapshot.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/tenant_dialogs.dart' as dialogs;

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
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: Text(
          'Manage Tenants',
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
              tooltip: 'Bed bookings',
              icon: const Icon(Icons.event_available),
              onPressed: () => context.push('/bookings')),
          IconButton(
            icon: const Icon(
              CupertinoIcons.person_badge_plus,
              color: AppTheme.primaryColor,
            ),
            tooltip: 'Add Tenant',
            onPressed: () =>
                TenantsManagementScreen.showAddTenantDialog(context),
          ),
        ],
      ),
      body: Column(
        children: [
          // Search Bar
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
            child: Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(30),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.05),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: TextField(
                controller: _searchController,
                onChanged: (value) {
                  setState(() {
                    _searchQuery = value.toLowerCase();
                  });
                },
                decoration: InputDecoration(
                  hintText: 'Search by name, phone or room...',
                  prefixIcon: const Icon(
                    CupertinoIcons.search,
                    color: AppTheme.softGrey,
                  ),
                  suffixIcon: _searchQuery.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            CupertinoIcons.xmark,
                            color: AppTheme.softGrey,
                          ),
                          onPressed: () {
                            _searchController.clear();
                            setState(() {
                              _searchQuery = '';
                            });
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 15,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: BlocBuilder<ManagementBloc, ManagementState>(
              builder: (context, state) {
                if (state is ManagementLoaded) {
                  if (state.isLoading && state.tenants.isEmpty) {
                    return const Center(
                      child: CircularProgressIndicator(
                        color: AppTheme.primaryColor,
                      ),
                    );
                  }

                  if (state.error != null && state.tenants.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            CupertinoIcons.exclamationmark_circle,
                            size: 64,
                            color: AppTheme.errorColor,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Error: ${state.error}',
                            style: const TextStyle(color: AppTheme.textColor),
                          ),
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: () {
                              context.read<ManagementBloc>().add(
                                    const LoadTenants(),
                                  );
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryColor,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(25),
                              ),
                            ),
                            child: const Text('Retry'),
                          ),
                        ],
                      ),
                    );
                  }

                  // Filter active tenants based on search query
                  final activeTenants = state.tenants.where((t) {
                    if (!t.active) return false;
                    if (_searchQuery.isEmpty) return true;

                    final room = state.rooms.firstWhere(
                      (r) => r.roomId == t.roomId,
                      orElse: () => RoomModel(
                        buildingId: '',
                        roomNumber: t.roomId,
                        totalCapacity: 0,
                        lowerBedsCount: 0,
                        upperBedsCount: 0,
                        lowerBedRent: 0,
                        upperBedRent: 0,
                        utilityCostMonthly: 0,
                      ),
                    );

                    return t.tenantName.toLowerCase().contains(_searchQuery) ||
                        t.phone.toLowerCase().contains(_searchQuery) ||
                        room
                            .displayName(state.rooms)
                            .toLowerCase()
                            .contains(_searchQuery);
                  }).toList();

                  if (activeTenants.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            _searchQuery.isEmpty
                                ? CupertinoIcons.person_2
                                : CupertinoIcons.search,
                            size: 64,
                            color: AppTheme.softGrey,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _searchQuery.isEmpty
                                ? 'No tenants found'
                                : 'No matches found',
                            style: Theme.of(context)
                                .textTheme
                                .titleLarge
                                ?.copyWith(color: AppTheme.softGrey),
                          ),
                          const SizedBox(height: 16),
                          if (_searchQuery.isEmpty)
                            ElevatedButton.icon(
                              onPressed: () =>
                                  TenantsManagementScreen.showAddTenantDialog(
                                context,
                              ),
                              icon: const Icon(CupertinoIcons.plus),
                              label: const Text('Add Tenant'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryColor,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(25),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }

                  return RefreshIndicator(
                    color: AppTheme.primaryColor,
                    onRefresh: () => refreshWorkspace(context),
                    child: ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                      itemCount: activeTenants.length,
                      itemBuilder: (context, index) {
                        final tenant = activeTenants[index];
                        // Find the room to get the room number
                        final room = state.rooms.firstWhere(
                          (r) => r.roomId == tenant.roomId,
                          orElse: () => RoomModel(
                            buildingId: '',
                            roomNumber: tenant
                                .roomId, // Fallback to showing ID if room not found
                            totalCapacity: 0,
                            lowerBedsCount: 0,
                            upperBedsCount: 0,
                            lowerBedRent: 0,
                            upperBedRent: 0,
                            utilityCostMonthly: 0,
                          ),
                        );

                        return Container(
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: AppTheme.cardDecoration,
                          child: ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 0,
                              right: 0,
                              top: 8,
                              bottom: 8,
                            ),
                            leading: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.primaryColor
                                    .withValues(alpha: 0.1),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                CupertinoIcons.person_fill,
                                color: AppTheme.primaryColor,
                              ),
                            ),
                            title: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Text(
                                  tenant.tenantName,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 16,
                                    color: AppTheme.textColor,
                                  ),
                                ),
                                if (tenant.checkoutDate != null &&
                                    tenant.active) ...[
                                  const SizedBox(width: 10),
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 2,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppTheme.warningColor
                                            .withValues(alpha: 0.1),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'Checkout: ${DateFormat('dd MMM').format(tenant.checkoutDate!)}',
                                        style: const TextStyle(
                                          color: AppTheme.warningColor,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    "Ph:${tenant.phone}",
                                    style: const TextStyle(
                                      color: AppTheme.secondaryTextColor,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${room.displayName(state.rooms)} | Due Day: ${tenant.rentDueDay}',
                                    style: const TextStyle(
                                      color: AppTheme.secondaryTextColor,
                                      fontSize: 13,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Text(
                                        'Rent: د.إ${tenant.rentAmount.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          color: AppTheme.textColor,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Text(
                                        'Adv: د.إ${tenant.advanceAmount.toStringAsFixed(0)}',
                                        style: const TextStyle(
                                          color: AppTheme.secondaryTextColor,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  _TenantsManagementScreenState
                                      ._buildPaymentStatusIndicator(
                                    tenant,
                                    state.payments,
                                  ),
                                  const SizedBox(height: 8),
                                  TextButton.icon(
                                    icon: const Icon(CupertinoIcons.chat_bubble,
                                        size: 18),
                                    label: const Text('WhatsApp'),
                                    style: TextButton.styleFrom(
                                      foregroundColor: const Color(0xff128c7e),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8),
                                    ),
                                    onPressed: () =>
                                        openTenantWhatsApp(context, tenant),
                                  ),
                                ],
                              ),
                            ),
                            trailing: PopupMenuButton<String>(
                              padding: EdgeInsets.zero,
                              icon: const Icon(
                                CupertinoIcons.ellipsis_vertical,
                                color: AppTheme.textColor,
                              ),
                              onSelected: (value) {
                                switch (value) {
                                  case 'transfer':
                                    showTenantTransfer(context, tenant);
                                    break;
                                  case 'share':
                                    openTenantSharing(context, tenant);
                                    break;
                                  case 'balance':
                                    _navigateToRentBalance(
                                      context,
                                      tenant.tenantId ?? '',
                                    );
                                    break;
                                  case 'edit':
                                    dialogs.showEditTenantDialog(context, tenant);
                                    break;
                                  case 'checkout':
                                    dialogs.showCheckoutDialog(
                                      context,
                                      tenant,
                                      state.payments,
                                    );
                                    break;
                                  case 'delete':
                                    dialogs.showDeleteTenantDialog(context, tenant);
                                    break;
                                }
                              },
                              itemBuilder: (context) => [
                                if (tenant.active)
                                  const PopupMenuItem(
                                      value: 'transfer',
                                      child: Text('Transfer tenant')),
                                const PopupMenuItem(
                                    value: 'share',
                                    child:
                                        Text('WhatsApp, invoice & receipts')),
                                const PopupMenuItem(
                                  value: 'balance',
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.creditcard,
                                        color: AppTheme.secondaryColor,
                                        size: 20,
                                      ),
                                      SizedBox(width: 12),
                                      Text('View Balance'),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'edit',
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.pencil,
                                        color: AppTheme.primaryColor,
                                        size: 20,
                                      ),
                                      SizedBox(width: 12),
                                      Text('Edit Tenant'),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'checkout',
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.square_arrow_right,
                                        color: AppTheme.warningColor,
                                        size: 20,
                                      ),
                                      SizedBox(width: 12),
                                      Text('Checkout Tenant'),
                                    ],
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'delete',
                                  child: Row(
                                    children: [
                                      Icon(
                                        CupertinoIcons.trash,
                                        color: AppTheme.errorColor,
                                        size: 20,
                                      ),
                                      SizedBox(width: 12),
                                      Text('Delete Tenant'),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  );
                }

                return const SizedBox.shrink();
              },
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildPaymentStatusIndicator(
    TenantModel tenant,
    List<PaymentModel> allPayments,
  ) {
    final now = DateTime.now();
    final currentMonth = '${now.year}-${now.month.toString().padLeft(2, '0')}';

    // Get all payments for current month
    final currentMonthPayments = allPayments
        .where(
          (p) =>
              p.tenantId == tenant.tenantId && p.paymentMonth == currentMonth,
        )
        .toList();

    // Calculate total paid this month
    final totalPaid = currentMonthPayments.fold<double>(
      0,
      (sum, p) => sum + p.amount,
    );
    final expectedRent = BillingSnapshot.rentForMonth(tenant, now);
    final balance = expectedRent - totalPaid;

    // Fully paid or overpaid
    if (balance <= 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            CupertinoIcons.checkmark_circle_fill,
            color: AppTheme.successColor,
            size: 14,
          ),
          const SizedBox(width: 4),
          Text(
            totalPaid > expectedRent ? 'Overpaid' : 'Paid',
            style: const TextStyle(
              color: AppTheme.successColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    // Partially paid
    if (totalPaid > 0) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            CupertinoIcons.exclamationmark_triangle,
            color: AppTheme.warningColor,
            size: 14,
          ),
          const SizedBox(width: 4),
          Text(
            'Partial - د.إ${balance.toStringAsFixed(0)} due',
            style: const TextStyle(
              color: AppTheme.warningColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    // Not paid - check if overdue
    final dueDay = tenant.rentDueDay;
    final currentDay = now.day;

    if (currentDay > dueDay) {
      // Overdue (red)
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(CupertinoIcons.exclamationmark_circle,
              color: AppTheme.errorColor, size: 14),
          const SizedBox(width: 4),
          Text(
            'Overdue - د.إ${expectedRent.toStringAsFixed(0)}',
            style: const TextStyle(
              color: AppTheme.errorColor,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      );
    }

    // Pending but not yet due (orange/grey)
    final daysUntilDue = dueDay - currentDay;
    final statusText = daysUntilDue == 0
        ? 'Due Today'
        : 'Due in $daysUntilDue day${daysUntilDue == 1 ? '' : 's'}';

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          CupertinoIcons.clock,
          color: daysUntilDue <= 3
              ? AppTheme.warningColor
              : AppTheme.secondaryTextColor,
          size: 14,
        ),
        const SizedBox(width: 4),
        Text(
          statusText,
          style: TextStyle(
            color: daysUntilDue <= 3
                ? AppTheme.warningColor
                : AppTheme.secondaryTextColor,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  void _navigateToRentBalance(BuildContext context, String tenantId) {
    context.push('/tenants/${Uri.encodeComponent(tenantId)}/rent-balance');
  }
}
