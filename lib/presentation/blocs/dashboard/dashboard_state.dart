part of 'dashboard_bloc.dart';

abstract class DashboardState extends Equatable {
  const DashboardState();

  @override
  List<Object> get props => [];
}

class DashboardInitial extends DashboardState {}

class DashboardLoading extends DashboardState {}

class DashboardLoaded extends DashboardState {
  final int totalBuildings;
  final int totalRooms;
  final int totalBeds;
  final int occupiedBeds;
  final int vacantBeds;
  final int availableRooms;
  final int reservedBeds;
  final double rentCollected;
  final double totalExpenses;
  final double profit;

  /// This month, worked out exactly like the Financials page.
  final MonthFinancials? month;

  /// Tenants living here now.
  final int activeTenants;

  /// Active tenants with a checkout in the next 14 days, soonest first.
  final List<TenantModel> leavingSoon;

  /// Reserved bookings moving in within 14 days, soonest first.
  final List<BookingModel> arrivingSoon;

  const DashboardLoaded({
    required this.totalBuildings,
    required this.totalRooms,
    required this.totalBeds,
    required this.occupiedBeds,
    required this.vacantBeds,
    this.availableRooms = 0,
    this.reservedBeds = 0,
    required this.rentCollected,
    required this.totalExpenses,
    required this.profit,
    this.month,
    this.activeTenants = 0,
    this.leavingSoon = const [],
    this.arrivingSoon = const [],
  });

  /// Unpaid rent this month whose due day is today or within a week.
  List<TenantPaymentStatus> get dueThisWeek {
    final m = month;
    if (m == null) return const [];
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day);
    final end = start.add(const Duration(days: 7));
    return m.tenants
        .where((t) =>
            t.status == PaymentStatus.upcoming &&
            !t.dueDate.isBefore(start) &&
            !t.dueDate.isAfter(end))
        .toList();
  }

  /// Rent past its due day: nothing paid, or part paid and late.
  List<TenantPaymentStatus> get overdue {
    final m = month;
    if (m == null) return const [];
    final now = DateTime.now();
    return m.tenants
        .where((t) =>
            t.status == PaymentStatus.overdue ||
            (t.status == PaymentStatus.partial && t.isLate(now)))
        .toList();
  }

  @override
  List<Object> get props => [
        totalBuildings,
        totalRooms,
        totalBeds,
        occupiedBeds,
        vacantBeds,
        availableRooms,
        reservedBeds,
        rentCollected,
        totalExpenses,
        profit,
        activeTenants,
        leavingSoon,
        arrivingSoon,
        if (month != null) month!,
      ];
}

class DashboardError extends DashboardState {
  final String message;

  const DashboardError(this.message);

  @override
  List<Object> get props => [message];
}
