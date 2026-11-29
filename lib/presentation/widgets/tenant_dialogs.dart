/// Tenant add, edit, check-out and delete dialogs.
library;

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/bed_model.dart';
import '../../data/models/tenant_model.dart';
import '../../data/models/payment_model.dart';
import '../theme/app_theme.dart';

void showAddTenantDialog(
  BuildContext context, {
  String? preSelectedBuildingId,
  String? preSelectedRoomId,
  String? preSelectedBedId,
  double? preSelectedRentAmount,
}) async {
  final managementBloc = context.read<ManagementBloc>();
  managementBloc.add(const LoadBuildings());
  managementBloc.add(const LoadRooms());

  if (!context.mounted) return;

  final nameController = TextEditingController();
  final phoneController = TextEditingController();
  final rentController = TextEditingController(
    text: preSelectedRentAmount?.toStringAsFixed(0) ?? '0',
  );
  final advanceController = TextEditingController(text: '0');
  DateTime selectedDate = DateTime.now();
  final dueDayController =
      TextEditingController(text: selectedDate.day.toString());
  String? selectedBuildingId = preSelectedBuildingId;
  String? selectedRoomId = preSelectedRoomId;
  String? selectedBedId = preSelectedBedId;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => BlocProvider.value(
      value: managementBloc,
      child: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          List<BuildingModel> buildings = [];
          List<RoomModel> rooms = [];
          List<BedModel> allBeds = [];

          if (state is ManagementLoaded) {
            buildings = state.buildings;
            rooms = state.rooms;
            allBeds = state.beds;
          }

          return StatefulBuilder(
            builder: (context, setState) {
              final filteredRooms = selectedBuildingId != null
                  ? rooms
                      .where(
                        (r) =>
                            !r.isFlat &&
                            r.buildingId.trim() == selectedBuildingId!.trim() &&
                            r.isAvailable(rooms),
                      )
                      .toList()
                  : <RoomModel>[];

              return Container(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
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
                        'Add Tenant',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textColor,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: nameController,
                        decoration: const InputDecoration(
                          labelText: 'Tenant Name',
                          prefixIcon: Icon(CupertinoIcons.person),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: phoneController,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          prefixIcon: Icon(CupertinoIcons.phone),
                        ),
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String>(
                        icon: const Icon(CupertinoIcons.chevron_down),
                        isExpanded: true,
                        initialValue: selectedBuildingId,
                        decoration: const InputDecoration(
                          labelText: 'Building',
                          prefixIcon: Icon(CupertinoIcons.building_2_fill),
                        ),
                        items: buildings
                            .map<DropdownMenuItem<String>>(
                              (b) => DropdownMenuItem<String>(
                                value: b.buildingId,
                                child: Text(b.buildingName),
                              ),
                            )
                            .toList(),
                        onChanged: (value) => setState(() {
                          selectedBuildingId = value;
                          selectedRoomId = null;
                          selectedBedId = null;
                        }),
                      ),
                      if (selectedBuildingId != null) ...[
                        const SizedBox(height: 16),
                        if (filteredRooms.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8.0),
                            child: Text(
                              'No rooms found for this building.',
                              style: TextStyle(color: AppTheme.errorColor),
                            ),
                          )
                        else
                          DropdownButtonFormField<String>(
                            itemHeight: null,
                            isDense: false,
                            icon: const Icon(CupertinoIcons.chevron_down),
                            isExpanded: true,
                            initialValue: selectedRoomId,
                            decoration: const InputDecoration(
                              labelText: 'Room',
                              prefixIcon:
                                  Icon(CupertinoIcons.rectangle_split_3x1),
                            ),
                            items: filteredRooms
                                .map<DropdownMenuItem<String>>(
                                  (r) => DropdownMenuItem<String>(
                                    value: r.roomId,
                                    child: Text(r.displayName(rooms),
                                        softWrap: true,
                                        maxLines: null,
                                        overflow: TextOverflow.visible),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) => setState(() {
                              selectedRoomId = value;
                              selectedBedId = null;
                            }),
                          ),
                      ],
                      if (selectedRoomId != null) ...[
                        const SizedBox(height: 16),
                        Builder(
                          builder: (context) {
                            final beds = allBeds
                                .where(
                                  (b) =>
                                      b.roomId == selectedRoomId &&
                                      b.status == BedStatus.vacant &&
                                      !(state is ManagementLoaded &&
                                          state.reservedBedIds
                                              .contains(b.bedId)),
                                )
                                .toList();
                            final lowerBeds = beds
                                .where((b) => b.bedType == BedType.lower)
                                .toList();
                            final upperBeds = beds
                                .where((b) => b.bedType == BedType.upper)
                                .toList();

                            final selectedRoom = rooms.firstWhere(
                              (r) => r.roomId == selectedRoomId,
                              orElse: () => RoomModel(
                                buildingId: '',
                                roomNumber: '',
                                totalCapacity: 0,
                                lowerBedsCount: 0,
                                upperBedsCount: 0,
                                lowerBedRent: 0,
                                upperBedRent: 0,
                                utilityCostMonthly: 0,
                              ),
                            );

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  selectedRoom.isWholeUnit
                                      ? 'Select unit'
                                      : 'Select Bed Type',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.secondaryTextColor,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ChoiceChip(
                                        label: Text(
                                          '${selectedRoom.isWholeUnit ? 'Unit' : 'Lower'} (د.إ${selectedRoom.lowerBedRent.toStringAsFixed(0)})',
                                        ),
                                        selected: selectedBedId != null &&
                                            allBeds
                                                    .firstWhere(
                                                      (b) =>
                                                          b.bedId ==
                                                          selectedBedId,
                                                      orElse: () => BedModel(
                                                        roomId: '',
                                                        bedType: BedType.lower,
                                                        status:
                                                            BedStatus.occupied,
                                                      ),
                                                    )
                                                    .bedType ==
                                                BedType.lower,
                                        onSelected: lowerBeds.isNotEmpty
                                            ? (selected) {
                                                if (selected) {
                                                  setState(() {
                                                    selectedBedId =
                                                        lowerBeds.first.bedId;
                                                    rentController.text =
                                                        selectedRoom
                                                            .lowerBedRent
                                                            .toString();
                                                  });
                                                }
                                              }
                                            : null,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    if (!selectedRoom.isWholeUnit)
                                      Expanded(
                                        child: ChoiceChip(
                                          label: Text(
                                            'Upper (د.إ${selectedRoom.upperBedRent.toStringAsFixed(0)})',
                                          ),
                                          selected: selectedBedId != null &&
                                              allBeds
                                                      .firstWhere(
                                                        (b) =>
                                                            b.bedId ==
                                                            selectedBedId,
                                                        orElse: () => BedModel(
                                                          roomId: '',
                                                          bedType:
                                                              BedType.lower,
                                                          status: BedStatus
                                                              .occupied,
                                                        ),
                                                      )
                                                      .bedType ==
                                                  BedType.upper,
                                          onSelected: upperBeds.isNotEmpty
                                              ? (selected) {
                                                  if (selected) {
                                                    setState(() {
                                                      selectedBedId =
                                                          upperBeds.first.bedId;
                                                      rentController.text =
                                                          selectedRoom
                                                              .upperBedRent
                                                              .toString();
                                                    });
                                                  }
                                                }
                                              : null,
                                        ),
                                      ),
                                  ],
                                ),
                                if (lowerBeds.isEmpty && upperBeds.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8.0),
                                    child: Text(
                                      'No beds available in this room.',
                                      style: TextStyle(
                                        color: AppTheme.errorColor,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                              ],
                            );
                          },
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: rentController,
                              decoration: const InputDecoration(
                                labelText: 'Monthly Rent',
                                prefixIcon:
                                    Icon(CupertinoIcons.money_dollar_circle),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: advanceController,
                              decoration: const InputDecoration(
                                labelText: 'Advance',
                                prefixIcon:
                                    Icon(CupertinoIcons.money_dollar_circle),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: dueDayController,
                              decoration: const InputDecoration(
                                labelText: 'Rent Due Day',
                                prefixIcon: Icon(CupertinoIcons.calendar),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: InkWell(
                              onTap: () async {
                                final date = await showDatePicker(
                                  context: context,
                                  initialDate: selectedDate,
                                  firstDate: DateTime(2020),
                                  lastDate: DateTime.now()
                                      .add(const Duration(days: 180)),
                                  builder: (context, child) {
                                    return Theme(
                                      data: Theme.of(context).copyWith(
                                        colorScheme: const ColorScheme.light(
                                          primary: AppTheme.primaryColor,
                                          onPrimary: Colors.white,
                                          onSurface: AppTheme.textColor,
                                        ),
                                      ),
                                      child: child!,
                                    );
                                  },
                                );
                                if (date != null) {
                                  setState(() {
                                    selectedDate = date;
                                    dueDayController.text = date.day.toString();
                                  });
                                }
                              },
                              child: InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'Joining Date',
                                  prefixIcon: Icon(CupertinoIcons.calendar),
                                ),
                                child: Text(
                                  DateFormat('dd MMM yyyy')
                                      .format(selectedDate),
                                  style: const TextStyle(fontSize: 14),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),
                      ElevatedButton(
                        onPressed: (selectedBuildingId == null ||
                                selectedRoomId == null ||
                                selectedBedId == null)
                            ? null
                            : () {
                                final tenant = TenantModel(
                                  tenantName: nameController.text,
                                  phone: phoneController.text,
                                  buildingId: selectedBuildingId!,
                                  roomId: selectedRoomId!,
                                  bedId: selectedBedId!,
                                  rentAmount:
                                      double.tryParse(rentController.text) ?? 0,
                                  advanceAmount:
                                      double.tryParse(advanceController.text) ??
                                          0,
                                  joiningDate: selectedDate,
                                  rentDueDay:
                                      int.tryParse(dueDayController.text) ?? 1,
                                  active: true,
                                );
                                managementBloc.add(AddTenant(tenant));
                                Navigator.pop(context);
                              },
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Add Tenant'),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

void showEditTenantDialog(BuildContext context, TenantModel tenant) async {
  final managementBloc = context.read<ManagementBloc>();
  managementBloc.add(const LoadBuildings());
  managementBloc.add(const LoadRooms());

  if (!context.mounted) return;

  final nameController = TextEditingController(text: tenant.tenantName);
  final phoneController = TextEditingController(text: tenant.phone);
  final rentController = TextEditingController(
    text: tenant.rentAmount.toString(),
  );
  final advanceController = TextEditingController(
    text: tenant.advanceAmount.toString(),
  );
  final dueDayController = TextEditingController(
    text: tenant.rentDueDay.toString(),
  );

  // Initialize with current values
  String? selectedBuildingId = tenant.buildingId;
  String? selectedRoomId = tenant.roomId;
  String? selectedBedId = tenant.bedId;

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => BlocProvider.value(
      value: managementBloc,
      child: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          List<BuildingModel> buildings = [];
          List<RoomModel> rooms = [];
          List<BedModel> allBeds = [];

          if (state is ManagementLoaded) {
            buildings = state.buildings;
            rooms = state.rooms;
            allBeds = state.beds;
          }

          return StatefulBuilder(
            builder: (context, setState) {
              // Calculate filtered rooms based on selected building
              final filteredRooms = selectedBuildingId != null
                  ? rooms
                      .where(
                        (r) =>
                            !r.isFlat &&
                            r.buildingId.trim() == selectedBuildingId!.trim(),
                      )
                      .toList()
                  : <RoomModel>[];

              return Container(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).viewInsets.bottom,
                ),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                ),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(24),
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
                        'Edit Tenant',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.textColor,
                        ),
                      ),
                      const SizedBox(height: 24),
                      TextField(
                        controller: nameController,
                        decoration: const InputDecoration(
                          labelText: 'Tenant Name',
                          prefixIcon: Icon(CupertinoIcons.person),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: phoneController,
                        decoration: const InputDecoration(
                          labelText: 'Phone Number',
                          prefixIcon: Icon(CupertinoIcons.phone),
                        ),
                        keyboardType: TextInputType.phone,
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<String>(
                        icon: const Icon(CupertinoIcons.chevron_down),
                        isExpanded: true,
                        initialValue: selectedBuildingId,
                        decoration: const InputDecoration(
                          labelText: 'Building',
                          prefixIcon: Icon(CupertinoIcons.building_2_fill),
                        ),
                        items: buildings
                            .map<DropdownMenuItem<String>>(
                              (b) => DropdownMenuItem<String>(
                                value: b.buildingId,
                                child: Text(b.buildingName),
                              ),
                            )
                            .toList(),
                        onChanged: (value) => setState(() {
                          selectedBuildingId = value;
                          selectedRoomId = null;
                          selectedBedId = null;
                        }),
                      ),
                      if (selectedBuildingId != null) ...[
                        const SizedBox(height: 16),
                        if (filteredRooms.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 8.0),
                            child: Text(
                              'No rooms found for this building.',
                              style: TextStyle(color: AppTheme.errorColor),
                            ),
                          )
                        else
                          DropdownButtonFormField<String>(
                            itemHeight: null,
                            isDense: false,
                            icon: const Icon(CupertinoIcons.chevron_down),
                            isExpanded: true,
                            initialValue: selectedRoomId,
                            decoration: const InputDecoration(
                              labelText: 'Room',
                              prefixIcon:
                                  Icon(CupertinoIcons.rectangle_split_3x1),
                            ),
                            items: filteredRooms
                                .map<DropdownMenuItem<String>>(
                                  (r) => DropdownMenuItem<String>(
                                    value: r.roomId,
                                    child: Text(r.displayName(rooms),
                                        softWrap: true,
                                        maxLines: null,
                                        overflow: TextOverflow.visible),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) => setState(() {
                              selectedRoomId = value;
                              selectedBedId = null;
                            }),
                          ),
                      ],
                      if (selectedRoomId != null) ...[
                        const SizedBox(height: 16),
                        Builder(
                          builder: (context) {
                            final roomBeds = allBeds
                                .where((b) => b.roomId == selectedRoomId)
                                .toList();
                            final beds = roomBeds
                                .where(
                                  (b) =>
                                      (b.status == BedStatus.vacant &&
                                          !(state is ManagementLoaded &&
                                              state.reservedBedIds
                                                  .contains(b.bedId))) ||
                                      b.bedId == tenant.bedId,
                                )
                                .toList();

                            final lowerBeds = beds
                                .where((b) => b.bedType == BedType.lower)
                                .toList();
                            final upperBeds = beds
                                .where((b) => b.bedType == BedType.upper)
                                .toList();

                            final selectedRoom = rooms.firstWhere(
                              (r) => r.roomId == selectedRoomId,
                              orElse: () => RoomModel(
                                buildingId: '',
                                roomNumber: '',
                                totalCapacity: 0,
                                lowerBedsCount: 0,
                                upperBedsCount: 0,
                                lowerBedRent: 0,
                                upperBedRent: 0,
                                utilityCostMonthly: 0,
                              ),
                            );

                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  selectedRoom.isWholeUnit
                                      ? 'Select unit'
                                      : 'Select Bed Type',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.secondaryTextColor,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: ChoiceChip(
                                        label: Text(
                                          '${selectedRoom.isWholeUnit ? 'Unit' : 'Lower'} (د.إ${selectedRoom.lowerBedRent.toStringAsFixed(0)})',
                                        ),
                                        selected: selectedBedId != null &&
                                            allBeds
                                                    .firstWhere(
                                                      (b) =>
                                                          b.bedId ==
                                                          selectedBedId,
                                                      orElse: () => BedModel(
                                                        roomId: '',
                                                        bedType: BedType.lower,
                                                        status:
                                                            BedStatus.occupied,
                                                      ),
                                                    )
                                                    .bedType ==
                                                BedType.lower,
                                        onSelected: lowerBeds.isNotEmpty
                                            ? (selected) {
                                                if (selected) {
                                                  setState(() {
                                                    selectedBedId =
                                                        lowerBeds.first.bedId;
                                                    rentController.text =
                                                        selectedRoom
                                                            .lowerBedRent
                                                            .toString();
                                                  });
                                                }
                                              }
                                            : null,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    if (!selectedRoom.isWholeUnit)
                                      Expanded(
                                        child: ChoiceChip(
                                          label: Text(
                                            'Upper (د.إ${selectedRoom.upperBedRent.toStringAsFixed(0)})',
                                          ),
                                          selected: selectedBedId != null &&
                                              allBeds
                                                      .firstWhere(
                                                        (b) =>
                                                            b.bedId ==
                                                            selectedBedId,
                                                        orElse: () => BedModel(
                                                          roomId: '',
                                                          bedType:
                                                              BedType.lower,
                                                          status: BedStatus
                                                              .occupied,
                                                        ),
                                                      )
                                                      .bedType ==
                                                  BedType.upper,
                                          onSelected: upperBeds.isNotEmpty
                                              ? (selected) {
                                                  if (selected) {
                                                    setState(() {
                                                      selectedBedId =
                                                          upperBeds.first.bedId;
                                                      rentController.text =
                                                          selectedRoom
                                                              .upperBedRent
                                                              .toString();
                                                    });
                                                  }
                                                }
                                              : null,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: rentController,
                              decoration: const InputDecoration(
                                labelText: 'Monthly Rent',
                                prefixIcon:
                                    Icon(CupertinoIcons.money_dollar_circle),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: TextField(
                              controller: advanceController,
                              decoration: const InputDecoration(
                                labelText: 'Advance',
                                prefixIcon:
                                    Icon(CupertinoIcons.money_dollar_circle),
                              ),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: dueDayController,
                        decoration: const InputDecoration(
                          labelText: 'Rent Due Day',
                          prefixIcon: Icon(CupertinoIcons.calendar),
                        ),
                        keyboardType: TextInputType.number,
                      ),
                      const SizedBox(height: 32),
                      ElevatedButton(
                        onPressed: (selectedBuildingId == null ||
                                selectedRoomId == null ||
                                selectedBedId == null)
                            ? null
                            : () {
                                final updatedTenant = tenant.copyWith(
                                  tenantName: nameController.text,
                                  phone: phoneController.text,
                                  buildingId: selectedBuildingId!,
                                  roomId: selectedRoomId!,
                                  bedId: selectedBedId!,
                                  rentAmount:
                                      double.tryParse(rentController.text) ?? 0,
                                  advanceAmount:
                                      double.tryParse(advanceController.text) ??
                                          0,
                                  rentDueDay:
                                      int.tryParse(dueDayController.text) ?? 1,
                                );
                                managementBloc.add(UpdateTenant(updatedTenant));
                                Navigator.pop(context);
                              },
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                        ),
                        child: const Text('Save Changes'),
                      ),
                      const SizedBox(height: 16),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    ),
  );
}

void showCheckoutDialog(
  BuildContext context,
  TenantModel tenant,
  List<PaymentModel> allPayments,
) {
  final managementBloc = context.read<ManagementBloc>();

  // Initial calculation setup
  DateTime now = DateTime.now();
  DateTime today = DateTime(now.year, now.month, now.day);
  DateTime checkoutDate = today;
  bool giveBackBalance = false;

  // Fixed calculations for initial static values
  final joiningDate = DateTime(
    tenant.joiningDate.year,
    tenant.joiningDate.month,
    tenant.joiningDate.day,
  );
  final tenantPayments =
      allPayments.where((p) => p.tenantId == tenant.tenantId).toList();
  final totalPaid = tenantPayments.fold<double>(
    0,
    (sum, p) => sum + p.amount,
  );

  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => BlocProvider.value(
      value: managementBloc,
      child: StatefulBuilder(
        builder: (context, setModalState) {
          // Recalculate based on current state (checkoutDate)
          final stayDuration = checkoutDate.difference(joiningDate).inDays + 1;
          final stayDays = stayDuration > 0 ? stayDuration : 0;

          // Prorated Rent Calculation
          // Using 30 days as a standard month for daily rate
          final dailyRate = tenant.rentAmount / 30;
          final totalProratedDue = dailyRate * stayDays;

          // Total amount they should have paid vs what they actually paid
          final rentBalance = totalProratedDue - totalPaid;

          // Advance is always handled separately or added to balance
          final advanceAmount = tenant.advanceAmount;

          // Final settlement calculation
          // positive = Collect more, negative = Refund needed
          final calculatedSettlement = rentBalance - advanceAmount;

          // If giveBackBalance is true and calculatedSettlement is negative,
          // we will record the absolute value as a refund expense.
          final actualRefund = (giveBackBalance && calculatedSettlement < 0)
              ? calculatedSettlement.abs()
              : 0.0;

          return Container(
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
                Row(
                  children: [
                    const Icon(CupertinoIcons.square_arrow_right,
                        color: AppTheme.warningColor),
                    const SizedBox(width: 12),
                    const Text(
                      'Checkout Tenant',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textColor,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Text(
                  tenant.tenantName,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.primaryColor,
                  ),
                ),
                const SizedBox(height: 16),
                InkWell(
                  onTap: () async {
                    final pickedDate = await showDatePicker(
                      context: context,
                      initialDate: checkoutDate,
                      firstDate: joiningDate,
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                    );
                    if (pickedDate != null) {
                      setModalState(() => checkoutDate = pickedDate);
                    }
                  },
                  child: InputDecorator(
                    decoration: const InputDecoration(
                      labelText: 'Checkout Date',
                      prefixIcon: Icon(CupertinoIcons.calendar),
                    ),
                    child: Text(
                      DateFormat('dd MMM yyyy').format(checkoutDate),
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 8),
                _buildSettlementRow('Joining Date',
                    DateFormat('dd MMM yyyy').format(joiningDate)),
                _buildSettlementRow('Stay Duration', '$stayDays Days'),
                _buildSettlementRow(
                    'Total Paid', 'د.إ${totalPaid.toStringAsFixed(0)}',
                    valueColor: AppTheme.successColor),
                _buildSettlementRow('Prorated Rent',
                    'د.إ${totalProratedDue.toStringAsFixed(0)}'),
                _buildSettlementRow(
                    'Advance Amount', 'د.إ${advanceAmount.toStringAsFixed(0)}',
                    valueColor: AppTheme.secondaryColor),
                const Divider(height: 24),
                _buildSettlementRow(
                  calculatedSettlement >= 0
                      ? 'Collect Remaining'
                      : 'Refund Outstanding',
                  'د.إ${calculatedSettlement.abs().toStringAsFixed(0)}',
                  valueColor: calculatedSettlement >= 0
                      ? AppTheme.errorColor
                      : AppTheme.successColor,
                  isBold: true,
                ),
                if (calculatedSettlement < 0) ...[
                  const SizedBox(height: 16),
                  CheckboxListTile(
                    value: giveBackBalance,
                    activeColor: AppTheme.primaryColor,
                    title: const Text(
                      'Give back balance rent',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: Text(
                      'Subtract د.إ${calculatedSettlement.abs().toStringAsFixed(0)} from income',
                      style: const TextStyle(fontSize: 12),
                    ),
                    onChanged: (val) {
                      setModalState(() => giveBackBalance = val ?? false);
                    },
                    contentPadding: EdgeInsets.zero,
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton(
                  onPressed: () {
                    final now = DateTime.now();
                    final today = DateTime(now.year, now.month, now.day);
                    final checkoutDateOnly = DateTime(
                      checkoutDate.year,
                      checkoutDate.month,
                      checkoutDate.day,
                    );
                    final isFuture = checkoutDateOnly.isAfter(today);

                    managementBloc.add(CheckoutTenant(
                      tenant,
                      checkoutDate: checkoutDate,
                      refundAmount: actualRefund > 0 ? actualRefund : null,
                    ));
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(isFuture
                            ? '${tenant.tenantName} checkout scheduled for ${DateFormat('dd MMM yyyy').format(checkoutDate)}'
                            : '${tenant.tenantName} checked out successfully'),
                        backgroundColor: AppTheme.successColor,
                      ),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.warningColor,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Confirm Checkout'),
                ),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Cancel'),
                ),
                const SizedBox(height: 16),
              ],
            ),
          );
        },
      ),
    ),
  );
}

Widget _buildSettlementRow(
  String label,
  String value, {
  Color? valueColor,
  bool isBold = false,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.bold : FontWeight.normal,
            color: AppTheme.secondaryTextColor,
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.bold : FontWeight.w500,
            color: valueColor ?? AppTheme.secondaryTextColor,
          ),
        ),
      ],
    ),
  );
}

void showDeleteTenantDialog(BuildContext context, TenantModel tenant) {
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
              'Delete Tenant',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppTheme.errorColor,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Are you sure you want to delete ${tenant.tenantName}? This action cannot be undone, and the bed will be marked as vacant.',
              style: const TextStyle(
                color: AppTheme.secondaryTextColor,
                fontSize: 16,
              ),
            ),
            const SizedBox(height: 32),
            ElevatedButton(
              onPressed: () {
                if (tenant.tenantId != null) {
                  managementBloc.add(DeleteTenant(tenant.tenantId!));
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
              child: const Text('Delete Permanently'),
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: () => Navigator.pop(context),
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: const Text('Cancel'),
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    ),
  );
}
