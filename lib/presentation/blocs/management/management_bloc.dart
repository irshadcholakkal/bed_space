import '../../../data/models/booking_model.dart';
import 'dart:async';
import 'package:uuid/uuid.dart';
import 'package:intl/intl.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:equatable/equatable.dart';
import '../../../data/models/building_model.dart';
import '../../../data/models/room_model.dart';
import '../../../data/models/tenant_model.dart';
import '../../../data/models/payment_model.dart';
import '../../../data/models/bed_model.dart';
import '../../../data/models/expense_model.dart';
import '../../../data/repositories/management_repository.dart';

part 'management_event.dart';
part 'management_state.dart';

class ManagementBloc extends Bloc<ManagementEvent, ManagementState> {
  final ManagementRepository _repository;

  ManagementBloc({required ManagementRepository repository})
      : _repository = repository,
        super(ManagementInitial()) {
    on<LoadAllManagementData>(_onLoadAllManagementData);

    on<LoadBuildings>(_onLoadBuildings);
    on<AddBuilding>(_onAddBuilding);
    on<UpdateBuilding>(_onUpdateBuilding);
    on<DeleteBuilding>(_onDeleteBuilding);

    on<LoadRooms>(_onLoadRooms);
    on<AddRoom>(_onAddRoom);
    on<UpdateRoom>(_onUpdateRoom);
    on<DeleteRoom>(_onDeleteRoom);

    on<LoadTenants>(_onLoadTenants);
    on<AddTenant>(_onAddTenant);
    on<UpdateTenant>(_onUpdateTenant);
    on<DeleteTenant>(_onDeleteTenant);
    on<CheckoutTenant>(_onCheckoutTenant);

    on<AddPayment>(_onAddPayment);
    on<DeletePayment>(_onDeletePayment);

    on<AddExpense>(_onAddExpense);
    on<DeleteExpense>(_onDeleteExpense);

    on<LoadTenantBalance>(_onLoadTenantBalance);
  }

  Future<void> _onCheckoutTenant(
    CheckoutTenant event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final chDate = event.checkoutDate;
      final checkoutDateOnly = DateTime(chDate.year, chDate.month, chDate.day);

      final isFuture = checkoutDateOnly.isAfter(today);

      if (isFuture) {
        // Scheduled checkout: Update checkout date but keep tenant active
        final updatedTenant = event.tenant.copyWith(
          checkoutDate: checkoutDateOnly,
        );
        await _repository.updateTenant(updatedTenant);
      } else {
        // Immediate checkout (Today or Past)
        await _repository.checkoutTenant(
          tenant: event.tenant,
          checkoutDate: checkoutDateOnly,
          refundAmount: event.refundAmount,
        );
      }

      // Read the committed local checkout immediately.
      final tenants = await _repository.getTenants();
      final beds = await _repository.getBeds();
      emit(_currentState.copyWith(
        tenants: tenants,
        beds: beds,
        isLoading: false,
      ));
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  ManagementLoaded get _currentState {
    if (state is ManagementLoaded) {
      return state as ManagementLoaded;
    }
    return const ManagementLoaded();
  }

  // --- Load All (Startup Optimization with Local Sync) ---

  Future<void> _onLoadAllManagementData(
    LoadAllManagementData event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));

    // Use the stream from repository for local-first loading
    await emit.forEach<Map<String, dynamic>>(
      _repository.getAllDataStream(),
      onData: (data) {
        return _currentState.copyWith(
          buildings: data['buildings'] as List<BuildingModel>,
          rooms: data['rooms'] as List<RoomModel>,
          tenants: data['tenants'] as List<TenantModel>,
          payments: data['payments'] as List<PaymentModel>,
          beds: data['beds'] as List<BedModel>,
          expenses: data['expenses'] as List<ExpenseModel>,
          bookings: data['bookings'] as List<BookingModel>? ?? const [],
          // Saved data shows instantly. Only a device that has never
          // downloaded this workspace waits for the first download.
          isLoading: data['downloaded'] != true &&
              data['source'] != 'sync_finished' &&
              (data['rooms'] as List).isEmpty &&
              (data['buildings'] as List).isEmpty &&
              (data['tenants'] as List).isEmpty,
        );
      },
      onError: (error, stackTrace) {
        return _currentState.copyWith(
          error: error.toString(),
          isLoading: false,
        );
      },
    );
  }

  // --- Buildings ---

  Future<void> _onLoadBuildings(
    LoadBuildings event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.triggerSync(); // Try to sync pending changes first
      final buildings = await _repository.getBuildings();
      final rooms = await _repository.getRooms();
      emit(_currentState.copyWith(
          buildings: buildings, rooms: rooms, isLoading: false));
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onAddBuilding(
    AddBuilding event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.addBuilding(event.building);
      // No need to manually fetch or emit here, the stream handles it
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onUpdateBuilding(
    UpdateBuilding event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.updateBuilding(event.building);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onDeleteBuilding(
    DeleteBuilding event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      // Its rooms and tenants would be left without a building.
      final rooms = await _repository.getRooms();
      if (rooms.any((room) => room.buildingId == event.buildingId)) {
        throw StateError("Delete or move this building's rooms first.");
      }
      await _repository.deleteBuilding(event.buildingId);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  // --- Rooms ---

  Future<void> _onLoadRooms(
    LoadRooms event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.triggerSync();
      final rooms = await _repository.getRooms();
      emit(_currentState.copyWith(rooms: rooms, isLoading: false));
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onAddRoom(AddRoom event, Emitter<ManagementState> emit) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final createdRoom = await _repository.addRoom(event.room);

      if (createdRoom.roomId != null && createdRoom.roomId!.isNotEmpty) {
        for (int i = 0; i < event.room.lowerBedsCount; i++) {
          await _repository.addBed(
            BedModel(
              roomId: createdRoom.roomId!,
              bedType: BedType.lower,
              bedId: const Uuid()
                  .v5(Namespace.url.value, '${createdRoom.roomId}/lower/$i'),
              status: BedStatus.vacant,
            ),
          );
        }
        for (int i = 0; i < event.room.upperBedsCount; i++) {
          await _repository.addBed(
            BedModel(
              roomId: createdRoom.roomId!,
              bedType: BedType.upper,
              bedId: const Uuid()
                  .v5(Namespace.url.value, '${createdRoom.roomId}/upper/$i'),
              status: BedStatus.vacant,
            ),
          );
        }
      }
      event.completion?.complete(createdRoom);
    } catch (e, stack) {
      event.completion?.completeError(e, stack);
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onUpdateRoom(
    UpdateRoom event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.updateRoom(event.room);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onDeleteRoom(
    DeleteRoom event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final rooms = await _repository.getRooms();
      if (rooms.any((room) => room.parentRoomId == event.roomId)) {
        throw StateError('Remove the subrooms before deleting this room.');
      }
      final bookings = await _repository.getBookings();
      if (bookings.any((booking) =>
          booking.roomId == event.roomId &&
          booking.status == BookingStatus.reserved)) {
        throw StateError('Cancel the bookings before deleting this room.');
      }
      // Cascade delete: Delete associated beds first
      final allBeds = await _repository.getBeds();
      final roomBeds = allBeds.where((b) => b.roomId == event.roomId).toList();
      final tenants = await _repository.getTenants();
      if (roomBeds.any((bed) => bed.status == BedStatus.occupied) ||
          tenants.any(
              (tenant) => tenant.roomId == event.roomId && tenant.active)) {
        throw StateError('Check out the tenants before deleting this room.');
      }

      for (final bed in roomBeds) {
        if (bed.bedId != null) {
          await _repository.deleteBed(bed.bedId!);
        }
      }

      await _repository.deleteRoom(event.roomId);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  // --- Tenants ---

  Future<void> _onLoadTenants(
    LoadTenants event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.triggerSync();
      final tenants = await _repository.getTenants();
      emit(_currentState.copyWith(tenants: tenants, isLoading: false));
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onAddTenant(
    AddTenant event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final rooms = await _repository.getRooms();
      final room =
          rooms.where((r) => r.roomId == event.tenant.roomId).firstOrNull;
      if (room == null || !room.isAvailable(rooms)) {
        throw StateError('Choose an available room for this tenant.');
      }
      // The id is set here so the move-in payment can point to the tenant.
      final tenant = event.tenant.tenantId?.isNotEmpty == true
          ? event.tenant
          : event.tenant.copyWith(tenantId: const Uuid().v4());
      await _repository.addTenant(tenant);
      if (event.firstRent > 0) {
        final joined = tenant.joiningDate;
        await _repository.addPayment(PaymentModel(
            tenantId: tenant.tenantId!,
            amount: event.firstRent,
            paymentMonth: DateFormat('yyyy-MM').format(joined),
            paidDate: DateTime.now()));
      }
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onUpdateTenant(
    UpdateTenant event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final oldTenant = await _repository.getTenantById(event.tenant.tenantId!);
      if (oldTenant != null && oldTenant.bedId != event.tenant.bedId) {
        final rooms = await _repository.getRooms();
        final beds = await _repository.getBeds();
        final tenants = await _repository.getTenants();
        final destination =
            beds.where((b) => b.bedId == event.tenant.bedId).firstOrNull;
        final room =
            rooms.where((r) => r.roomId == event.tenant.roomId).firstOrNull;
        if (destination == null ||
            room == null ||
            !room.isAvailable(rooms) ||
            destination.roomId != room.roomId ||
            room.buildingId != event.tenant.buildingId ||
            destination.status != BedStatus.vacant ||
            tenants.any((t) =>
                t.active &&
                t.tenantId != event.tenant.tenantId &&
                t.bedId == destination.bedId)) {
          throw StateError('Choose a vacant bed in an available room.');
        }
      }
      await _repository.updateTenant(event.tenant);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onDeleteTenant(
    DeleteTenant event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.deleteTenant(event.tenantId);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  // --- Payments ---

  Future<void> _onAddPayment(
    AddPayment event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.addPayment(event.payment);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onDeletePayment(
    DeletePayment event,
    Emitter<ManagementState> emit,
  ) async {
    try {
      await _repository.deletePayment(event.paymentId);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString()));
    }
  }

  // --- Expenses ---

  Future<void> _onAddExpense(
    AddExpense event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.addExpense(event.expense);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onDeleteExpense(
    DeleteExpense event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      await _repository.deleteExpense(event.expenseId);
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }

  Future<void> _onLoadTenantBalance(
    LoadTenantBalance event,
    Emitter<ManagementState> emit,
  ) async {
    emit(_currentState.copyWith(isLoading: true));
    try {
      final balance = await _repository.getTenantRentBalance(event.tenantId);
      emit(_currentState.copyWith(tenantBalance: balance, isLoading: false));
    } catch (e) {
      emit(_currentState.copyWith(error: e.toString(), isLoading: false));
    }
  }
}
