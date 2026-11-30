import 'dart:async';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../data/models/booking_model.dart';
import '../../../data/models/building_model.dart';
import '../../../data/models/expense_model.dart';
import '../../../data/models/month_financials.dart';
import '../../../data/models/payment_model.dart';
import '../../../data/models/room_model.dart';
import '../../../data/models/tenant_model.dart';
import '../../../data/repositories/management_repository.dart';

export '../../../data/models/month_financials.dart'
    show PaymentStatus, TenantPaymentStatus, MonthFinancials;

part 'financial_event.dart';
part 'financial_state.dart';

class FinancialBloc extends Bloc<FinancialEvent, FinancialState> {
  final ManagementRepository _repository;
  StreamSubscription? _dataSubscription;

  FinancialBloc({required ManagementRepository repository})
      : _repository = repository,
        super(FinancialInitial()) {
    on<FinancialLoadRequested>(_onFinancialLoadRequested);
    on<FinancialDataUpdated>(
        (event, emit) => emit(FinancialLoaded(event.summary)));
  }

  @override
  Future<void> close() {
    _dataSubscription?.cancel();
    return super.close();
  }

  Future<void> _onFinancialLoadRequested(
    FinancialLoadRequested event,
    Emitter<FinancialState> emit,
  ) async {
    // Show loading only when a different month (or nothing) is on screen.
    final current = state;
    if (current is! FinancialLoaded || current.month != event.month) {
      emit(FinancialLoading());
    }
    // Background sync - don't wait for it
    unawaited(_repository.syncWithSheets());
    _startDataSubscription(event.month);
  }

  void _startDataSubscription(String month) {
    _dataSubscription?.cancel();
    _dataSubscription = _repository.getAllDataStream().listen(
      (data) => add(FinancialDataUpdated(MonthFinancials.build(
        month: month,
        tenants: data['tenants'] as List<TenantModel>,
        payments: data['payments'] as List<PaymentModel>,
        rooms: data['rooms'] as List<RoomModel>,
        buildings: data['buildings'] as List<BuildingModel>,
        expenses: data['expenses'] as List<ExpenseModel>,
        bookings: data['bookings'] as List<BookingModel>? ?? const [],
      ))),
      onError: (e) {
        // Error handled silently as data will eventually sync
      },
    );
  }
}
