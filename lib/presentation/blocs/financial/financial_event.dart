part of 'financial_bloc.dart';

abstract class FinancialEvent extends Equatable {
  const FinancialEvent();

  @override
  List<Object> get props => [];
}

class FinancialLoadRequested extends FinancialEvent {
  final String month;

  const FinancialLoadRequested({required this.month});

  @override
  List<Object> get props => [month];
}

class FinancialDataUpdated extends FinancialEvent {
  final MonthFinancials summary;

  const FinancialDataUpdated(this.summary);

  @override
  List<Object> get props => [summary];
}
