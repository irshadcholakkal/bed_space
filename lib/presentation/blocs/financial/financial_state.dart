part of 'financial_bloc.dart';

abstract class FinancialState extends Equatable {
  const FinancialState();

  @override
  List<Object> get props => [];
}

class FinancialInitial extends FinancialState {}

class FinancialLoading extends FinancialState {}

class FinancialLoaded extends FinancialState {
  final MonthFinancials summary;

  const FinancialLoaded(this.summary);

  String get month => summary.month;
  List<TenantPaymentStatus> get tenantPayments => summary.tenants;
  double get expenses => summary.expenses;
  double get totalRefunds => summary.refunds;
  double get profit => summary.profit;
  List<ExpenseModel> get monthExpenses => summary.monthExpenses;

  @override
  List<Object> get props => [summary];
}
