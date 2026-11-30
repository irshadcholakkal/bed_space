import '../../../data/models/booking_model.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../data/models/building_model.dart';
import '../../../data/models/room_model.dart';
import '../../../data/models/bed_model.dart';
import '../../../data/models/payment_model.dart';
import '../../../data/models/expense_model.dart';
import '../../../data/models/month_financials.dart';
import '../../../data/models/tenant_model.dart';
import '../../../data/repositories/management_repository.dart';
import 'package:intl/intl.dart';

part 'dashboard_event.dart';
part 'dashboard_state.dart';

class DashboardBloc extends Bloc<DashboardEvent, DashboardState> {
  final ManagementRepository _repository;

  DashboardBloc({
    required ManagementRepository repository,
  })  : _repository = repository,
        super(DashboardInitial()) {
    on<DashboardLoadRequested>(_onDashboardLoadRequested);
  }

  Future<void> _onDashboardLoadRequested(
    DashboardLoadRequested event,
    Emitter<DashboardState> emit,
  ) async {
    emit(DashboardLoading());

    await emit.forEach<Map<String, dynamic>>(
      _repository.getAllDataStream(),
      onData: (data) {
        final buildings = data['buildings'] as List<BuildingModel>;
        final rooms = data['rooms'] as List<RoomModel>;
        final beds = data['beds'] as List<BedModel>;
        final payments = data['payments'] as List<PaymentModel>;
        final reserved = (data['bookings'] as List<BookingModel>? ?? const [])
            .where((booking) => booking.status == BookingStatus.reserved)
            .map((booking) => booking.bedId)
            .toSet();

        // Calculate statistics
        final totalBeds = beds.length;
        final occupiedBeds =
            beds.where((b) => b.status == BedStatus.occupied).length;
        final occupiedIds = (data['tenants'] as List<TenantModel>? ?? const [])
            .where((tenant) => tenant.active)
            .map((tenant) => tenant.bedId)
            .toSet();
        final availableBeds = beds
            .where((b) =>
                b.status == BedStatus.vacant &&
                !reserved.contains(b.bedId) &&
                !occupiedIds.contains(b.bedId) &&
                rooms.any((r) => r.roomId == b.roomId && r.isAvailable(rooms)))
            .toList();

        // Current month calculations
        final now = DateTime.now();
        final currentMonth =
            '${now.year}-${now.month.toString().padLeft(2, '0')}';
        final currentMonthPayments =
            payments.where((p) => p.paymentMonth == currentMonth).toList();
        final rentCollected =
            currentMonthPayments.fold<double>(0, (sum, p) => sum + p.amount);

        // Calculate total expenses for current month from the expenses table
        final monthExpenses = data['expenses'] as List<ExpenseModel>;
        final totalExpenses = monthExpenses
            .where((e) => DateFormat('yyyy-MM').format(e.date) == currentMonth)
            .fold<double>(0, (sum, e) => sum + e.amount);

        final profit = rentCollected - totalExpenses;

        final tenants = data['tenants'] as List<TenantModel>? ?? const [];
        final bookings = data['bookings'] as List<BookingModel>? ?? const [];
        final today = DateTime(now.year, now.month, now.day);
        final horizon = today.add(const Duration(days: 14));
        bool soon(DateTime date) {
          final day = DateTime(date.year, date.month, date.day);
          return !day.isBefore(today) && !day.isAfter(horizon);
        }

        final leavingSoon = tenants
            .where((t) =>
                t.active && t.checkoutDate != null && soon(t.checkoutDate!))
            .toList()
          ..sort((a, b) => a.checkoutDate!.compareTo(b.checkoutDate!));
        final arrivingSoon = bookings
            .where(
                (b) => b.status == BookingStatus.reserved && soon(b.moveInDate))
            .toList()
          ..sort((a, b) => a.moveInDate.compareTo(b.moveInDate));
        final month = MonthFinancials.build(
          month: currentMonth,
          tenants: tenants,
          payments: payments,
          rooms: rooms,
          buildings: buildings,
          expenses: monthExpenses,
          bookings: bookings,
          now: now,
        );

        return DashboardLoaded(
          totalBuildings: buildings.length,
          totalRooms: rooms.where((room) => !room.isFlat).length,
          totalBeds: totalBeds,
          occupiedBeds: occupiedBeds,
          vacantBeds: availableBeds.length,
          availableRooms: availableBeds.map((bed) => bed.roomId).toSet().length,
          reservedBeds: reserved.length,
          rentCollected: rentCollected,
          totalExpenses: totalExpenses,
          profit: profit,
          month: month,
          activeTenants: tenants.where((t) => t.active).length,
          leavingSoon: leavingSoon,
          arrivingSoon: arrivingSoon,
        );
      },
      onError: (e, _) => DashboardError(e.toString()),
    );
  }
}
