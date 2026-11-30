import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:uuid/uuid.dart';

import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import 'error_info.dart';
import 'form_sheet.dart';
import 'room_media_picker.dart';

/// Add a flat, a room, or a space inside [parentRoom] (a flat or main room).
void showAddRoomDialog(BuildContext context,
    {RoomModel? parentRoom, RoomType? initialType}) {
  final bloc = context.read<ManagementBloc>();
  bloc.add(const LoadBuildings());
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child:
              AddRoomForm(parentRoom: parentRoom, initialType: initialType)));
}

/// Room types as picture cards (shared with the edit form).
const roomTypeChoices = <ChoiceOption<RoomType>>[
  ChoiceOption(RoomType.bedspace, CupertinoIcons.bed_double, 'Bedspace',
      'Shared room, rented per bed'),
  ChoiceOption(RoomType.partition, CupertinoIcons.square_split_2x1, 'Partition',
      'One partitioned space'),
  ChoiceOption(
      RoomType.studio, CupertinoIcons.house, 'Studio', 'Self-contained unit'),
  ChoiceOption(RoomType.wholeRoom, Icons.meeting_room_outlined, 'Whole room',
      'Rented as one room'),
  ChoiceOption(RoomType.flat, CupertinoIcons.building_2_fill, 'Flat',
      'Holds rooms and spaces'),
];

/// The add-room form. Public for tests.
class AddRoomForm extends StatefulWidget {
  final RoomModel? parentRoom;
  final RoomType? initialType;
  const AddRoomForm({super.key, this.parentRoom, this.initialType});

  @override
  State<AddRoomForm> createState() => _AddRoomFormState();
}

class _AddRoomFormState extends State<AddRoomForm> {
  final _name = TextEditingController();
  final _lowerRent = TextEditingController(text: '650');
  final _upperRent = TextEditingController(text: '600');
  final _unitRent = TextEditingController();
  final _media = GlobalKey<RoomMediaPickerState>();
  final _roomId = const Uuid().v4();
  late String? _buildingId = widget.parentRoom?.buildingId;
  late String? _parentId = widget.parentRoom?.roomId;
  late RoomType _type = widget.parentRoom == null
      ? widget.initialType ?? RoomType.bedspace
      : RoomType.bedspace;
  int _lower = 1;
  int _upper = 1;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name, _lowerRent, _upperRent, _unitRent]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _isFlat => _type == RoomType.flat;
  bool get _isUnit => _type != RoomType.bedspace && !_isFlat;

  void _setType(RoomType type) => setState(() {
        _type = type;
        _error = null;
        if (type == RoomType.flat) _parentId = null;
      });

  String _noun(RoomModel? parent) => _isFlat
      ? 'Flat'
      : (parent != null && !parent.isFlat ? 'Subroom' : 'Room');

  String get _summary {
    if (_isFlat) return 'After saving, add rooms and spaces inside this flat.';
    if (_isUnit) {
      final rent = parseMoney(_unitRent.text);
      return '1 ${_type.label.toLowerCase()}'
          '${rent == null ? '' : ' · ${formatMoney(rent)} a month'}';
    }
    final beds = _lower + _upper;
    if (beds == 0) {
      return 'No beds. Use this for a room that only holds subrooms.';
    }
    final lower = parseMoney(_lowerRent.text) ?? 0;
    final upper = parseMoney(_upperRent.text) ?? 0;
    return '$beds ${beds == 1 ? 'bed' : 'beds'} · up to '
        '${formatMoney(lower * _lower + upper * _upper)} a month when full';
  }

  Future<void> _save(List<RoomModel> rooms) async {
    if (_buildingId == null) {
      setState(() => _error = 'Choose a building.');
      return;
    }
    if (_name.text.trim().isEmpty) {
      setState(() => _error = 'Enter a name or number.');
      return;
    }
    final lower = _isFlat ? 0 : (_isUnit ? 1 : _lower);
    final upper = _isFlat || _isUnit ? 0 : _upper;
    final lowerRent = _isFlat
        ? 0.0
        : parseMoney(_isUnit ? _unitRent.text : _lowerRent.text) ??
            (lower == 0 ? 0.0 : null);
    final upperRent = _isFlat || _isUnit
        ? 0.0
        : parseMoney(_upperRent.text) ?? (upper == 0 ? 0.0 : null);
    if (lowerRent == null || upperRent == null) {
      setState(() => _error = _isUnit
          ? 'Enter the monthly rent.'
          : 'Enter the rent for each bed type.');
      return;
    }
    final room = RoomModel(
      roomType: _type,
      roomId: _roomId,
      buildingId: _buildingId!,
      parentRoomId: _isFlat ? null : _parentId,
      roomNumber: _name.text.trim(),
      totalCapacity: lower + upper,
      lowerBedsCount: lower,
      upperBedsCount: upper,
      lowerBedRent: lowerRent,
      upperBedRent: upperRent,
      utilityCostMonthly: 0,
    );
    try {
      room.validateHierarchy(rooms);
    } on ArgumentError catch (error) {
      setState(() => _error = '${error.message}');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final media = await _media.currentState?.uploadSelected() ?? const [];
      if (!mounted) return;
      final completion = Completer<RoomModel>();
      context.read<ManagementBloc>().add(AddRoom(
          RoomModel.fromJson({
            ...room.toJson(),
            'media_json': media.map((value) => value.toJson()).toList(),
          }),
          completion: completion));
      await completion.future;
      if (mounted) Navigator.pop(context);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = friendlyMessage(error);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final buildings =
            state is ManagementLoaded ? state.buildings : const [];
        final rooms = state is ManagementLoaded ? state.rooms : <RoomModel>[];
        // With a single building there is nothing to choose.
        if (_buildingId == null && buildings.length == 1) {
          _buildingId = buildings.first.buildingId;
        }
        final parent =
            rooms.where((room) => room.roomId == _parentId).firstOrNull;
        final noun = _noun(parent);
        final parents = rooms
            .where((room) =>
                !room.isSubroom &&
                room.buildingId == _buildingId &&
                room.roomId != null)
            .toList();

        return FormSheet(
          title: parent?.isFlat == true
              ? 'Add to ${parent!.displayName(rooms)}'
              : 'Add $noun',
          subtitle: _isFlat
              ? 'A flat groups the rooms and spaces inside it.'
              : 'Set up a space you rent out.',
          summary: _summary,
          error: _error,
          busy: _saving,
          busyLabel: 'Saving ${noun.toLowerCase()}…',
          actionLabel: 'Add $noun',
          onAction: () => _save(rooms),
          children: [
            FormSection(title: 'Location', children: [
              DropdownButtonFormField<String>(
                key: ValueKey('building/$_buildingId'),
                initialValue: _buildingId,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Building',
                    prefixIcon: Icon(CupertinoIcons.building_2_fill)),
                hint: buildings.isEmpty
                    ? const Text('Add a building first')
                    : null,
                items: [
                  for (final building in buildings)
                    DropdownMenuItem<String>(
                        value: building.buildingId,
                        child: Text(building.buildingName))
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _buildingId = value;
                          _parentId = null;
                        }),
              ),
              if (!_isFlat)
                DropdownButtonFormField<String>(
                  key: ValueKey('parent/$_buildingId/$_parentId'),
                  initialValue: _parentId ?? '',
                  isExpanded: true,
                  itemHeight: null,
                  decoration: const InputDecoration(
                      labelText: 'Inside flat or room (optional)',
                      prefixIcon: Icon(CupertinoIcons.arrow_branch)),
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Directly in the building')),
                    for (final room in parents)
                      DropdownMenuItem(
                          value: room.roomId,
                          child: Text(room.displayName(rooms))),
                  ],
                  onChanged: _buildingId == null || _saving
                      ? null
                      : (value) => setState(
                          () => _parentId = value == '' ? null : value),
                ),
            ]),
            FormSection(title: 'Type', children: [
              ChoiceCards<RoomType>(
                options: [
                  for (final option in roomTypeChoices)
                    // A flat sits directly in a building.
                    if (option.value != RoomType.flat || _parentId == null)
                      option
                ],
                selected: _type,
                onChanged: _saving ? null : _setType,
              ),
            ]),
            FormSection(title: 'Name', children: [
              TextField(
                controller: _name,
                enabled: !_saving,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                    labelText: '$noun Number / Name',
                    hintText: _isFlat ? 'e.g. 101' : 'e.g. 1, A or Garden'),
              ),
            ]),
            if (_type == RoomType.bedspace)
              FormSection(
                  title: 'Beds',
                  hint: 'Capacity is the total of lower and upper beds.',
                  children: [
                    CountStepper(
                        label: 'Lower beds',
                        value: _lower,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _lower = value)),
                    CountStepper(
                        label: 'Upper beds',
                        value: _upper,
                        onChanged: _saving
                            ? null
                            : (value) => setState(() => _upper = value)),
                  ]),
            if (!_isFlat) ...[
              FormSection(
                  title: 'Monthly rent',
                  hint: _isUnit ? 'Rented as one complete unit.' : null,
                  children: [
                    if (_isUnit)
                      MoneyField(
                          controller: _unitRent,
                          label: 'Monthly unit rent',
                          enabled: !_saving,
                          onChanged: (_) => setState(() => _error = null))
                    else
                      Row(children: [
                        Expanded(
                            child: MoneyField(
                                controller: _lowerRent,
                                label: 'Lower bed rent',
                                enabled: !_saving && _lower > 0,
                                onChanged: (_) => setState(() {}))),
                        const SizedBox(width: 12),
                        Expanded(
                            child: MoneyField(
                                controller: _upperRent,
                                label: 'Upper bed rent',
                                enabled: !_saving && _upper > 0,
                                onChanged: (_) => setState(() {}))),
                      ]),
                  ]),
              FormSection(title: 'Photos and videos', children: [
                RoomMediaPicker(key: _media, enabled: !_saving),
              ]),
            ],
          ],
        );
      });
}
