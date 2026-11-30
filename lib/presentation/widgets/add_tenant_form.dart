import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'form_sheet.dart';

/// Move a tenant into a free bed or unit.
void showAddTenantForm(
  BuildContext context, {
  String? buildingId,
  String? roomId,
  String? bedId,
  double? rent,
}) {
  final bloc = context.read<ManagementBloc>();
  bloc
    ..add(const LoadBuildings())
    ..add(const LoadRooms());
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: AddTenantForm(
              buildingId: buildingId,
              roomId: roomId,
              bedId: bedId,
              rent: rent)));
}

/// The add-tenant form. Public for tests.
class AddTenantForm extends StatefulWidget {
  final String? buildingId;
  final String? roomId;
  final String? bedId;
  final double? rent;
  const AddTenantForm(
      {super.key, this.buildingId, this.roomId, this.bedId, this.rent});

  @override
  State<AddTenantForm> createState() => _AddTenantFormState();
}

class _AddTenantFormState extends State<AddTenantForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  late final _rent =
      TextEditingController(text: widget.rent?.toStringAsFixed(0) ?? '');
  final _advance = TextEditingController();
  late String? _buildingId = widget.buildingId;
  late String? _roomId = widget.roomId;
  late String? _bedId = widget.bedId;
  DateTime _joining = DateUtils.dateOnly(DateTime.now());
  late int _dueDay = _joining.day;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name, _phone, _rent, _advance]) {
      controller.dispose();
    }
    super.dispose();
  }

  String _bedLabel(RoomModel room, BedModel bed, List<BedModel> roomBeds) {
    if (room.isWholeUnit) return room.roomType.label;
    final number = roomBeds
            .where((other) => other.bedType == bed.bedType)
            .toList()
            .indexOf(bed) +
        1;
    return '${bed.bedType == BedType.lower ? 'Lower' : 'Upper'} bed $number';
  }

  double _rentFor(RoomModel room, BedModel bed) =>
      bed.bedType == BedType.lower ? room.lowerBedRent : room.upperBedRent;

  String _ordinal(int day) {
    if (day >= 11 && day <= 13) return '${day}th';
    return switch (day % 10) {
      1 => '${day}st',
      2 => '${day}nd',
      3 => '${day}rd',
      _ => '${day}th',
    };
  }

  Future<void> _pickDate() async {
    final date = await showDatePicker(
        context: context,
        initialDate: _joining,
        firstDate: DateTime(2020),
        lastDate: DateTime.now().add(const Duration(days: 180)));
    if (date != null) {
      setState(() {
        _joining = date;
        _dueDay = date.day;
      });
    }
  }

  void _save() {
    if (_name.text.trim().isEmpty) {
      setState(() => _error = "Enter the tenant's name.");
      return;
    }
    if (_buildingId == null || _roomId == null || _bedId == null) {
      setState(() => _error = 'Choose the bed or unit they will rent.');
      return;
    }
    final rent = parseMoney(_rent.text);
    if (rent == null || rent == 0) {
      setState(() => _error = 'Enter the monthly rent.');
      return;
    }
    final advance =
        _advance.text.trim().isEmpty ? 0.0 : parseMoney(_advance.text);
    if (advance == null) {
      setState(
          () => _error = 'Enter a valid advance amount, or leave it empty.');
      return;
    }
    context.read<ManagementBloc>().add(AddTenant(TenantModel(
          tenantName: _name.text.trim(),
          phone: _phone.text.trim(),
          buildingId: _buildingId!,
          roomId: _roomId!,
          bedId: _bedId!,
          rentAmount: rent,
          advanceAmount: advance,
          joiningDate: _joining,
          rentDueDay: _dueDay,
          active: true,
        )));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final buildings = data?.buildings ?? const [];
        final rooms = data?.rooms ?? <RoomModel>[];
        final beds = data?.beds ?? <BedModel>[];
        final occupied = {
          for (final tenant in data?.tenants ?? const <TenantModel>[])
            if (tenant.active) tenant.bedId
        };
        bool free(BedModel bed) =>
            bed.status == BedStatus.vacant &&
            !(data?.reservedBedIds.contains(bed.bedId) ?? false) &&
            !occupied.contains(bed.bedId);
        List<BedModel> bedsOf(String? roomId) =>
            beds.where((bed) => bed.roomId == roomId).toList();

        if (_buildingId == null && buildings.length == 1) {
          _buildingId = buildings.first.buildingId;
        }
        final roomChoices = rooms
            .where((room) =>
                !room.isFlat &&
                room.buildingId == _buildingId &&
                room.isAvailable(rooms) &&
                (room.roomId == _roomId || bedsOf(room.roomId).any(free)))
            .toList();
        final room =
            rooms.where((value) => value.roomId == _roomId).firstOrNull;
        final roomBeds = bedsOf(_roomId);
        final freeBeds = roomBeds.where(free).toList();
        final bed = beds.where((value) => value.bedId == _bedId).firstOrNull;
        final rent = parseMoney(_rent.text);

        final summary = bed == null || room == null
            ? null
            : '${_bedLabel(room, bed, roomBeds)} in ${room.displayName(rooms)} · '
                'moves in ${DateFormat('d MMM yyyy').format(_joining)}'
                '${rent == null ? '' : ' · ${formatMoney(rent)} due on the ${_ordinal(_dueDay)}'}';

        return FormSheet(
          title: 'Add tenant',
          subtitle: 'Move someone into a free bed or unit.',
          summary: summary,
          error: _error,
          actionLabel: 'Add tenant',
          onAction: _save,
          children: [
            FormSection(title: 'Tenant', children: [
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Tenant Name',
                    prefixIcon: Icon(CupertinoIcons.person)),
              ),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                    labelText: 'Phone Number',
                    hintText: '+971…',
                    prefixIcon: Icon(CupertinoIcons.phone)),
              ),
            ]),
            FormSection(title: 'Bed', children: [
              DropdownButtonFormField<String>(
                key: ValueKey('building/$_buildingId'),
                initialValue: _buildingId,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Building',
                    prefixIcon: Icon(CupertinoIcons.building_2_fill)),
                items: [
                  for (final building in buildings)
                    DropdownMenuItem<String>(
                        value: building.buildingId,
                        child: Text(building.buildingName))
                ],
                onChanged: (value) => setState(() {
                  _buildingId = value;
                  _roomId = null;
                  _bedId = null;
                }),
              ),
              if (_buildingId != null)
                roomChoices.isEmpty
                    ? const _Note(
                        'No free beds or units in this building right now.')
                    : DropdownButtonFormField<String>(
                        key: ValueKey('room/$_buildingId/$_roomId'),
                        initialValue:
                            roomChoices.any((value) => value.roomId == _roomId)
                                ? _roomId
                                : null,
                        isExpanded: true,
                        itemHeight: null,
                        decoration: const InputDecoration(
                            labelText: 'Room',
                            prefixIcon:
                                Icon(CupertinoIcons.rectangle_split_3x1)),
                        items: [
                          for (final choice in roomChoices)
                            DropdownMenuItem(
                                value: choice.roomId,
                                child: Text(
                                    '${choice.displayName(rooms)} · '
                                    '${bedsOf(choice.roomId).where(free).length} free',
                                    softWrap: true)),
                        ],
                        onChanged: (value) => setState(() {
                          _roomId = value;
                          _bedId = null;
                          _error = null;
                        }),
                      ),
              if (room != null)
                freeBeds.isEmpty && bed == null
                    ? const _Note('Every bed in this room is taken.')
                    : Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final choice in {
                          ...freeBeds,
                          if (bed != null && bed.roomId == _roomId) bed
                        })
                          ChoiceChip(
                            key: ValueKey('bed-${choice.bedId}'),
                            label:
                                Text('${_bedLabel(room, choice, roomBeds)} · '
                                    '${formatMoney(_rentFor(room, choice))}'),
                            selected: choice.bedId == _bedId,
                            onSelected: (_) => setState(() {
                              _bedId = choice.bedId;
                              _rent.text =
                                  _rentFor(room, choice).toStringAsFixed(0);
                              _error = null;
                            }),
                          ),
                      ]),
            ]),
            FormSection(title: 'Rent', children: [
              Row(children: [
                Expanded(
                    child: MoneyField(
                        controller: _rent,
                        label: 'Monthly Rent',
                        onChanged: (_) => setState(() => _error = null))),
                const SizedBox(width: 12),
                Expanded(
                    child: MoneyField(
                        controller: _advance,
                        label: 'Advance',
                        helper: 'Optional')),
              ]),
              Row(children: [
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: _pickDate,
                    child: InputDecorator(
                      decoration: const InputDecoration(
                          labelText: 'Joining date',
                          prefixIcon: Icon(CupertinoIcons.calendar)),
                      child: Text(DateFormat('d MMM yyyy').format(_joining)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: DropdownButtonFormField<int>(
                    key: ValueKey('due/$_dueDay'),
                    initialValue: _dueDay,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Rent due on'),
                    items: [
                      for (var day = 1; day <= 31; day++)
                        DropdownMenuItem(
                            value: day,
                            child: Text('${_ordinal(day)} of month')),
                    ],
                    onChanged: (value) =>
                        setState(() => _dueDay = value ?? _dueDay),
                  ),
                ),
              ]),
            ]),
          ],
        );
      });
}

class _Note extends StatelessWidget {
  final String text;
  const _Note(this.text);
  @override
  Widget build(BuildContext context) => Row(children: [
        const Icon(CupertinoIcons.info, size: 16, color: AppTheme.errorColor),
        const SizedBox(width: 8),
        Expanded(
            child: Text(text,
                style:
                    const TextStyle(color: AppTheme.errorColor, fontSize: 13))),
      ]);
}
