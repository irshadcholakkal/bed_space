import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'error_info.dart';
import 'room_media_picker.dart';

/// Add a flat, a room, or a space inside [parentRoom] (a flat or main room).
void showAddRoomDialog(BuildContext context,
    {RoomModel? parentRoom, RoomType? initialType}) async {
  final managementBloc = context.read<ManagementBloc>();
  managementBloc.add(const LoadBuildings());

  if (!context.mounted) return;

  final roomNumberController = TextEditingController();
  final capacityController = TextEditingController(text: '2');
  final lowerBedsController = TextEditingController(text: '1');
  final upperBedsController = TextEditingController(text: '1');
  final lowerRentController = TextEditingController(text: '650');
  final upperRentController = TextEditingController(text: '600');

  String? selectedBuildingId = parentRoom?.buildingId;
  String? selectedParentId = parentRoom?.roomId;
  var selectedRoomType =
      parentRoom == null ? initialType ?? RoomType.bedspace : RoomType.bedspace;
  String? validationError;
  var saving = false;
  final mediaPicker = GlobalKey<RoomMediaPickerState>();
  final roomId = const Uuid().v4();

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
          if (state is ManagementLoaded) {
            buildings = state.buildings;
            rooms = state.rooms;
          }

          return StatefulBuilder(builder: (context, setState) {
            final isFlat = selectedRoomType == RoomType.flat;
            final parent = rooms
                .where((room) => room.roomId == selectedParentId)
                .firstOrNull;
            // Inside a flat it is a room; inside a room it is a subroom.
            final isSubroom = parent != null && !parent.isFlat;
            final noun = isFlat ? 'Flat' : (isSubroom ? 'Subroom' : 'Room');
            return PopScope(
                canPop: !saving,
                child: Container(
                  padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).viewInsets.bottom,
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    borderRadius:
                        BorderRadius.vertical(top: Radius.circular(20)),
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
                        Text(
                          parent?.isFlat == true
                              ? 'Add to ${parent!.displayName(rooms)}'
                              : 'Add $noun',
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.textColor,
                          ),
                        ),
                        const SizedBox(height: 24),
                        DropdownButtonFormField<String>(
                          icon: const Icon(CupertinoIcons.chevron_down),
                          initialValue: selectedBuildingId,
                          decoration: const InputDecoration(
                            labelText: 'Building',
                            prefixIcon: Icon(CupertinoIcons.building_2_fill),
                          ),
                          items: buildings
                              .map(
                                (b) => DropdownMenuItem(
                                  value: b.buildingId,
                                  child: Text(b.buildingName),
                                ),
                              )
                              .toList(),
                          onChanged: saving
                              ? null
                              : (value) => setState(() {
                                    selectedBuildingId = value;
                                    selectedParentId = null;
                                  }),
                        ),
                        if (!isFlat) ...[
                          const SizedBox(height: 16),
                          DropdownButtonFormField<String>(
                            itemHeight: null,
                            isDense: false,
                            icon: const Icon(CupertinoIcons.chevron_down),
                            key: ValueKey(
                                '$selectedBuildingId/$selectedParentId'),
                            initialValue: selectedParentId ?? '',
                            isExpanded: true,
                            decoration: const InputDecoration(
                              labelText: 'Inside flat or room (optional)',
                              helperText:
                                  'Choose the flat this space belongs to, or leave it directly in the building.',
                              helperMaxLines: 2,
                              prefixIcon: Icon(CupertinoIcons.arrow_branch),
                            ),
                            items: [
                              const DropdownMenuItem(
                                  value: '',
                                  child: Text('Directly in the building')),
                              ...rooms
                                  .where((room) =>
                                      !room.isSubroom &&
                                      room.buildingId == selectedBuildingId &&
                                      room.roomId != null)
                                  .map((room) => DropdownMenuItem(
                                      value: room.roomId,
                                      child: Text(room.displayName(rooms)))),
                            ],
                            onChanged: selectedBuildingId == null || saving
                                ? null
                                : (value) => setState(() {
                                      selectedParentId =
                                          value == '' ? null : value;
                                    }),
                          ),
                        ],
                        const SizedBox(height: 16),
                        DropdownButtonFormField<RoomType>(
                          key: ValueKey('type/${selectedParentId == null}'),
                          initialValue: selectedRoomType,
                          isExpanded: true,
                          decoration:
                              const InputDecoration(labelText: 'Rental type'),
                          items: [
                            // A flat sits directly in a building.
                            for (final type in RoomType.values.where((type) =>
                                type != RoomType.flat ||
                                selectedParentId == null))
                              DropdownMenuItem(
                                  value: type, child: Text(type.label))
                          ],
                          onChanged: saving
                              ? null
                              : (value) => setState(() {
                                    selectedRoomType = value!;
                                    capacityController.text =
                                        value == RoomType.bedspace ? '2' : '1';
                                    lowerBedsController.text = '1';
                                    upperBedsController.text =
                                        value == RoomType.bedspace ? '1' : '0';
                                    upperRentController.text =
                                        value == RoomType.bedspace
                                            ? '600'
                                            : '0';
                                  }),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          enabled: !saving,
                          controller: roomNumberController,
                          decoration: InputDecoration(
                            labelText: '$noun Number / Name',
                            prefixIcon:
                                const Icon(CupertinoIcons.rectangle_split_3x1),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (isFlat)
                          const Padding(
                              padding: EdgeInsets.only(bottom: 12),
                              child: Text(
                                  'After saving, add rooms, partitions, studios or bedspaces inside this flat from its menu.'))
                        else if (selectedRoomType == RoomType.bedspace) ...[
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  enabled: !saving,
                                  controller: capacityController,
                                  decoration: const InputDecoration(
                                    labelText: 'Capacity',
                                    prefixIcon: Icon(CupertinoIcons.person_2),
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
                                  enabled: !saving,
                                  controller: lowerBedsController,
                                  decoration: const InputDecoration(
                                    labelText: 'Lower Beds',
                                    prefixIcon: Icon(CupertinoIcons.bed_double),
                                  ),
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: TextField(
                                  enabled: !saving,
                                  controller: upperBedsController,
                                  decoration: const InputDecoration(
                                    labelText: 'Upper Beds',
                                    prefixIcon: Icon(CupertinoIcons.bed_double),
                                  ),
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                        ] else
                          const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text('Rented as one complete unit.')),
                        if (!isFlat)
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  enabled: !saving,
                                  controller: lowerRentController,
                                  decoration: InputDecoration(
                                    labelText:
                                        selectedRoomType == RoomType.bedspace
                                            ? 'Lower Rent'
                                            : 'Monthly unit rent',
                                    prefixIcon: Icon(
                                        CupertinoIcons.money_dollar_circle),
                                  ),
                                  keyboardType: TextInputType.number,
                                ),
                              ),
                              const SizedBox(width: 16),
                              if (selectedRoomType == RoomType.bedspace)
                                Expanded(
                                  child: TextField(
                                    enabled: !saving,
                                    controller: upperRentController,
                                    decoration: const InputDecoration(
                                      labelText: 'Upper Rent',
                                      prefixIcon: Icon(
                                          CupertinoIcons.money_dollar_circle),
                                    ),
                                    keyboardType: TextInputType.number,
                                  ),
                                ),
                            ],
                          ),
                        const SizedBox(height: 24),
                        RoomMediaPicker(key: mediaPicker, enabled: !saving),
                        const SizedBox(height: 32),
                        if (validationError != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Text(validationError!,
                                style: const TextStyle(
                                    color: AppTheme.errorColor)),
                          ),
                        ElevatedButton(
                          onPressed: selectedBuildingId == null || saving
                              ? null
                              : () async {
                                  final lower = isFlat
                                      ? 0
                                      : int.tryParse(lowerBedsController.text);
                                  final upper = isFlat
                                      ? 0
                                      : int.tryParse(upperBedsController.text);
                                  final capacity = isFlat
                                      ? 0
                                      : int.tryParse(capacityController.text);
                                  final lowerRent = isFlat
                                      ? 0.0
                                      : double.tryParse(
                                          lowerRentController.text);
                                  final upperRent = isFlat
                                      ? 0.0
                                      : double.tryParse(
                                          upperRentController.text);
                                  if (roomNumberController.text
                                          .trim()
                                          .isEmpty ||
                                      lower == null ||
                                      upper == null ||
                                      lower < 0 ||
                                      upper < 0 ||
                                      capacity != lower + upper ||
                                      lowerRent == null ||
                                      upperRent == null ||
                                      !lowerRent.isFinite ||
                                      !upperRent.isFinite ||
                                      lowerRent < 0 ||
                                      upperRent < 0) {
                                    setState(() => validationError =
                                        'Enter a name, non-negative beds and rents. Capacity must equal lower + upper beds. Use 0 beds for a room that only contains subrooms.');
                                    return;
                                  }
                                  final room = RoomModel(
                                    roomType: selectedRoomType,
                                    roomId: roomId,
                                    buildingId: selectedBuildingId!,
                                    parentRoomId:
                                        isFlat ? null : selectedParentId,
                                    roomNumber:
                                        roomNumberController.text.trim(),
                                    totalCapacity: capacity!,
                                    lowerBedsCount: lower,
                                    upperBedsCount: upper,
                                    lowerBedRent: lowerRent,
                                    upperBedRent: upperRent,
                                    utilityCostMonthly: 0,
                                  );
                                  try {
                                    room.validateHierarchy(rooms);
                                  } on ArgumentError catch (error) {
                                    setState(() => validationError =
                                        error.message.toString());
                                    return;
                                  }
                                  setState(() {
                                    saving = true;
                                    validationError = null;
                                  });
                                  try {
                                    final media = await mediaPicker
                                        .currentState!
                                        .uploadSelected();
                                    if (!context.mounted) return;
                                    final completion = Completer<RoomModel>();
                                    managementBloc.add(AddRoom(
                                        RoomModel.fromJson({
                                          ...room.toJson(),
                                          'media_json': media
                                              .map((value) => value.toJson())
                                              .toList(),
                                        }),
                                        completion: completion));
                                    await completion.future;
                                    if (context.mounted) {
                                      Navigator.pop(context);
                                    }
                                  } catch (error) {
                                    if (context.mounted) {
                                      setState(() {
                                        saving = false;
                                        validationError =
                                            friendlyMessage(error);
                                      });
                                    }
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                          child: Text(saving
                              ? 'Saving ${noun.toLowerCase()}...'
                              : 'Add $noun'),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                ));
          });
        },
      ),
    ),
  );
}
