import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/room_model.dart';
import '../../data/repositories/management_repository.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'add_room_dialog.dart' show roomTypeChoices;
import 'error_info.dart';
import 'form_sheet.dart';

/// Edit a flat, room or space: type, name, beds, rents and availability.
Future<void> showRoomEditSheet(BuildContext context, RoomModel room,
    {VoidCallback? onDelete}) {
  final repository = context.read<ManagementRepository>();
  final bloc = context.read<ManagementBloc>();
  return showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: RoomEditForm(
              room: room, repository: repository, onDelete: onDelete)));
}

String _amount(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(2);

/// The edit-room form. Public for tests.
class RoomEditForm extends StatefulWidget {
  final RoomModel room;
  final ManagementRepository repository;
  final VoidCallback? onDelete;
  const RoomEditForm(
      {super.key, required this.room, required this.repository, this.onDelete});

  @override
  State<RoomEditForm> createState() => _RoomEditFormState();
}

class _RoomEditFormState extends State<RoomEditForm> {
  RoomModel get _old => widget.room;
  late final _name = TextEditingController(text: _old.roomNumber);
  late final _lowerRent = TextEditingController(
      text: _old.isWholeUnit || _old.isFlat ? '' : _amount(_old.lowerBedRent));
  late final _upperRent = TextEditingController(
      text: _old.isWholeUnit || _old.isFlat ? '' : _amount(_old.upperBedRent));
  late final _unitRent = TextEditingController(
      text: _old.isWholeUnit ? _amount(_old.lowerBedRent) : '');
  late final _landlordRent = TextEditingController(
      text: _old.monthlyRent == 0 ? '' : _amount(_old.monthlyRent));
  late RoomType _type = _old.roomType;
  late int _lower = _old.lowerBedsCount;
  late int _upper = _old.upperBedsCount;
  late bool _available = _old.available;
  late String? _parent = _old.parentRoomId;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _lowerRent,
      _upperRent,
      _unitRent,
      _landlordRent
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _isFlat => _type == RoomType.flat;
  bool get _isUnit => _type != RoomType.bedspace && !_isFlat;
  String get _noun => _isFlat ? 'Flat' : (_isUnit ? 'Unit' : 'Room');

  /// The room as it would be saved, or an error message.
  (RoomModel?, String?) _build() {
    if (_name.text.trim().isEmpty) return (null, 'Enter a name or number.');
    final lower = _isFlat ? 0 : (_isUnit ? 1 : _lower);
    final upper = _isFlat || _isUnit ? 0 : _upper;
    final lowerRent = _isFlat
        ? 0.0
        : parseMoney(_isUnit ? _unitRent.text : _lowerRent.text) ??
            (!_isUnit && lower == 0 ? 0.0 : null);
    final upperRent = _isFlat || _isUnit
        ? 0.0
        : parseMoney(_upperRent.text) ?? (upper == 0 ? 0.0 : null);
    if (lowerRent == null || upperRent == null) {
      return (
        null,
        _isUnit
            ? 'Enter the monthly rent.'
            : 'Enter the rent for each bed type.'
      );
    }
    final landlord = _landlordRent.text.trim().isEmpty
        ? 0.0
        : parseMoney(_landlordRent.text);
    if (landlord == null) {
      return (null, 'Enter a valid landlord rent, or leave it empty.');
    }
    return (
      RoomModel(
          roomId: _old.roomId,
          roomType: _type,
          buildingId: _old.buildingId,
          roomNumber: _name.text.trim(),
          parentRoomId: _isFlat ? null : _parent,
          available: _available,
          media: _old.media,
          totalCapacity: lower + upper,
          lowerBedsCount: lower,
          upperBedsCount: upper,
          lowerBedRent: lowerRent,
          upperBedRent: upperRent,
          utilityCostMonthly: _old.utilityCostMonthly,
          monthlyRent: landlord),
      null
    );
  }

  /// What will change, in plain words.
  List<String> _changes(RoomModel? next, List<RoomModel> rooms) {
    if (next == null) return const [];
    String parentName(String? id) => id == null
        ? 'the building'
        : rooms.where((r) => r.roomId == id).firstOrNull?.displayName(rooms) ??
            'another room';
    return [
      if (next.roomType != _old.roomType) next.roomType.label.toLowerCase(),
      if (next.roomNumber != _old.roomNumber) 'name',
      if (next.parentRoomId != _old.parentRoomId)
        'moves into ${parentName(next.parentRoomId)}',
      if (next.lowerBedsCount + next.upperBedsCount !=
              _old.lowerBedsCount + _old.upperBedsCount &&
          next.roomType == RoomType.bedspace)
        '${next.lowerBedsCount + next.upperBedsCount} '
            '${next.lowerBedsCount + next.upperBedsCount == 1 ? 'bed' : 'beds'}',
      if (next.lowerBedRent != _old.lowerBedRent ||
          next.upperBedRent != _old.upperBedRent)
        'rent',
      if (next.monthlyRent != _old.monthlyRent) 'landlord rent',
      if (next.available != _old.available)
        next.available ? 'open for tenants' : 'closed to new tenants',
    ];
  }

  Future<void> _save(List<RoomModel> rooms) async {
    final (next, problem) = _build();
    if (next == null) {
      setState(() => _error = problem);
      return;
    }
    try {
      next.validateHierarchy(rooms);
    } on ArgumentError catch (error) {
      setState(() => _error = '${error.message}');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.updateRoom(next);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context);
      messenger
          ?.showSnackBar(SnackBar(content: Text('${next.roomNumber} saved.')));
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
        final data = state is ManagementLoaded ? state : null;
        final rooms = data?.rooms ?? [_old];
        final beds = (data?.beds ?? const <BedModel>[])
            .where((bed) => bed.roomId == _old.roomId)
            .toList();
        // Beds with a tenant or a booking cannot be removed.
        final inUseIds = {
          for (final tenant in data?.tenants ?? const [])
            if (tenant.active) tenant.bedId,
          ...?data?.reservedBedIds,
        };
        int inUse(BedType type) => beds
            .where((bed) =>
                bed.bedType == type &&
                (bed.status != BedStatus.vacant ||
                    inUseIds.contains(bed.bedId)))
            .length;
        final lowerInUse = inUse(BedType.lower);
        final upperInUse = inUse(BedType.upper);
        final occupied = lowerInUse + upperInUse;
        final hasChildren = rooms.any((r) => r.parentRoomId == _old.roomId);
        final building = data?.buildings
            .where((b) => b.buildingId == _old.buildingId)
            .firstOrNull;
        final (next, _) = _build();
        final changes = _changes(next, rooms);
        final types = roomTypeChoices
            .where((option) => (option.value == RoomType.flat) == _old.isFlat)
            .toList();

        return FormSheet(
          title: 'Edit ${_old.isFlat ? 'flat' : _old.displayName(rooms)}',
          subtitle: [
            if (building != null) building.buildingName,
            if (occupied > 0) '$occupied in use',
          ].join(' · '),
          summary: changes.isEmpty
              ? 'No changes yet.'
              : 'Changes: ${changes.join(' · ')}',
          error: _error,
          busy: _saving,
          busyLabel: 'Saving…',
          actionLabel: 'Save changes',
          onAction: changes.isEmpty ? null : () => _save(rooms),
          children: [
            if (types.length > 1)
              FormSection(
                title: 'Type',
                hint: occupied > 0 && _type != _old.roomType
                    ? 'Tenants or bookings here may block changing the type.'
                    : null,
                children: [
                  ChoiceCards<RoomType>(
                    options: types,
                    selected: _type,
                    onChanged: _saving
                        ? null
                        : (type) => setState(() {
                              _type = type;
                              _error = null;
                            }),
                  ),
                ],
              ),
            FormSection(title: 'Name', children: [
              TextField(
                controller: _name,
                enabled: !_saving,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                decoration: InputDecoration(
                    labelText: '$_noun Number / Name',
                    prefixIcon: const Icon(Icons.meeting_room_outlined)),
              ),
              if (!_isFlat)
                DropdownButtonFormField<String>(
                  key: ValueKey('parent/$_parent'),
                  initialValue: _parent ?? '',
                  isExpanded: true,
                  itemHeight: null,
                  decoration: InputDecoration(
                      labelText: 'Located',
                      helperText: hasChildren
                          ? 'It has rooms inside it, so it stays where it is.'
                          : null,
                      prefixIcon: const Icon(CupertinoIcons.building_2_fill)),
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Directly in the building')),
                    for (final room in rooms.where((room) =>
                        !room.isSubroom &&
                        room.roomId != _old.roomId &&
                        room.buildingId == _old.buildingId))
                      DropdownMenuItem(
                          value: room.roomId,
                          child: Text('Inside ${room.displayName(rooms)}')),
                  ],
                  onChanged: _saving || hasChildren
                      ? null
                      : (value) =>
                          setState(() => _parent = value == '' ? null : value),
                ),
            ]),
            if (_isFlat)
              const FormSection(title: 'Inside', children: [
                Text(
                    'A flat holds rooms, partitions, studios and bedspaces. '
                    'Set beds and rents on each of them.',
                    style: TextStyle(color: AppTheme.secondaryTextColor)),
              ])
            else if (!_isUnit)
              FormSection(
                title: 'Beds',
                hint: occupied > 0
                    ? '$occupied ${occupied == 1 ? 'bed is' : 'beds are'} '
                        'occupied or booked, so the count cannot go below that.'
                    : null,
                children: [
                  CountStepper(
                      label: 'Lower beds',
                      value: _lower,
                      min: lowerInUse,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _lower = value)),
                  CountStepper(
                      label: 'Upper beds',
                      value: _upper,
                      min: upperInUse,
                      onChanged: _saving
                          ? null
                          : (value) => setState(() => _upper = value)),
                ],
              ),
            if (!_isFlat)
              FormSection(
                title: 'Rent',
                hint: 'For new tenants. Current tenants keep the rent '
                    'they agreed.',
                children: [
                  if (_isUnit)
                    MoneyField(
                        controller: _unitRent,
                        label: 'Monthly unit rent',
                        enabled: !_saving,
                        onChanged: (_) => setState(() => _error = null))
                  else ...[
                    if (_lower > 0)
                      MoneyField(
                          controller: _lowerRent,
                          label: 'Lower bed rent',
                          enabled: !_saving,
                          onChanged: (_) => setState(() => _error = null)),
                    if (_upper > 0)
                      MoneyField(
                          controller: _upperRent,
                          label: 'Upper bed rent',
                          enabled: !_saving,
                          onChanged: (_) => setState(() => _error = null)),
                  ],
                ],
              ),
            FormSection(title: 'Costs', children: [
              MoneyField(
                  controller: _landlordRent,
                  label: 'Rent you pay the landlord',
                  helper: 'Optional · used for profit in Financials',
                  enabled: !_saving,
                  onChanged: (_) => setState(() => _error = null)),
            ]),
            FormSection(title: 'Availability', children: [
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Open for new tenants'),
                subtitle: Text(_available
                    ? 'Free beds show in Available rooms.'
                    : 'Hidden from Available rooms. Current tenants stay.'),
                value: _available,
                onChanged: _saving
                    ? null
                    : (value) => setState(() => _available = value),
              ),
            ]),
            if (widget.onDelete != null)
              Padding(
                padding: const EdgeInsets.only(top: 16),
                child: TextButton.icon(
                  style: TextButton.styleFrom(
                      foregroundColor: AppTheme.errorColor),
                  onPressed: _saving
                      ? null
                      : () {
                          Navigator.pop(context);
                          widget.onDelete!();
                        },
                  icon: const Icon(CupertinoIcons.trash),
                  label: Text('Delete ${_noun.toLowerCase()}'),
                ),
              ),
          ],
        );
      });
}
