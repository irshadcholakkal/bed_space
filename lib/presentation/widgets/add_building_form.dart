import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/building_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'form_sheet.dart';

/// Add a building.
void showAddBuildingForm(BuildContext context) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(context,
      (_) => BlocProvider.value(value: bloc, child: const AddBuildingForm()));
}

/// The add-building form. Public for tests.
class AddBuildingForm extends StatefulWidget {
  const AddBuildingForm({super.key});
  @override
  State<AddBuildingForm> createState() => _AddBuildingFormState();
}

class _AddBuildingFormState extends State<AddBuildingForm> {
  final _name = TextEditingController();
  final _address = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save(List<BuildingModel> existing) {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the building name.');
      return;
    }
    if (existing.any((building) =>
        building.buildingName.trim().toLowerCase() == name.toLowerCase())) {
      setState(() => _error = 'You already have a building called "$name".');
      return;
    }
    context.read<ManagementBloc>().add(AddBuilding(BuildingModel(
        buildingName: name, address: _address.text.trim(), totalRooms: 0)));
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final existing =
            state is ManagementLoaded ? state.buildings : <BuildingModel>[];
        final name = _name.text.trim();
        return FormSheet(
          title: 'Add building',
          subtitle: 'Then add its flats and rooms.',
          summary: name.isEmpty
              ? null
              : '$name · room count updates as you add rooms',
          error: _error,
          actionLabel: 'Add building',
          onAction: () => _save(existing),
          children: [
            FormSection(title: 'Building', children: [
              TextField(
                controller: _name,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                onSubmitted: (_) => _save(existing),
                decoration: const InputDecoration(
                    labelText: 'Building Name',
                    hintText: 'e.g. Al Nahda Residence',
                    prefixIcon: Icon(CupertinoIcons.building_2_fill)),
              ),
              TextField(
                controller: _address,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 2,
                minLines: 1,
                decoration: const InputDecoration(
                    labelText: 'Address',
                    hintText: 'Area, street, city',
                    helperText: 'Optional. Shown on shared vacancy messages.',
                    prefixIcon: Icon(CupertinoIcons.location)),
              ),
            ]),
          ],
        );
      });
}

/// Edit a building's name and address. [onDelete] offers deletion.
void showEditBuildingForm(BuildContext context, BuildingModel building,
    {VoidCallback? onDelete}) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: EditBuildingForm(building: building, onDelete: onDelete)));
}

/// The edit-building form. Public for tests.
class EditBuildingForm extends StatefulWidget {
  final BuildingModel building;
  final VoidCallback? onDelete;
  const EditBuildingForm({super.key, required this.building, this.onDelete});
  @override
  State<EditBuildingForm> createState() => _EditBuildingFormState();
}

class _EditBuildingFormState extends State<EditBuildingForm> {
  late final _name = TextEditingController(text: widget.building.buildingName);
  late final _address = TextEditingController(text: widget.building.address);
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  void _save(List<BuildingModel> existing) {
    final name = _name.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter the building name.');
      return;
    }
    if (existing.any((other) =>
        other.buildingId != widget.building.buildingId &&
        other.buildingName.trim().toLowerCase() == name.toLowerCase())) {
      setState(() => _error = 'You already have a building called "$name".');
      return;
    }
    context.read<ManagementBloc>().add(UpdateBuilding(widget.building
        .copyWith(buildingName: name, address: _address.text.trim())));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(content: Text('$name saved.')));
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final id = widget.building.buildingId;
        final rooms = (data?.rooms ?? const [])
            .where((room) => room.buildingId == id)
            .toList();
        final roomIds = {for (final room in rooms) room.roomId};
        final beds = (data?.beds ?? const [])
            .where((bed) => roomIds.contains(bed.roomId))
            .length;
        final tenants = (data?.tenants ?? const [])
            .where((tenant) => tenant.active && tenant.buildingId == id)
            .length;
        final changes = [
          if (_name.text.trim() != widget.building.buildingName) 'name',
          if (_address.text.trim() != widget.building.address) 'address',
        ];
        String count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

        return FormSheet(
          title: 'Edit building',
          subtitle: [
            count(rooms.length, 'room'),
            count(beds, 'bed'),
            count(tenants, 'tenant'),
          ].join(' · '),
          summary: changes.isEmpty
              ? 'No changes yet.'
              : 'Changes: ${changes.join(' · ')}',
          error: _error,
          actionLabel: 'Save changes',
          onAction:
              changes.isEmpty ? null : () => _save(data?.buildings ?? const []),
          children: [
            FormSection(title: 'Building', children: [
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Building Name',
                    prefixIcon: Icon(CupertinoIcons.building_2_fill)),
              ),
              TextField(
                controller: _address,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 2,
                minLines: 1,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Address',
                    hintText: 'Area, street, city',
                    helperText: 'Optional. Shown on shared vacancy messages.',
                    prefixIcon: Icon(CupertinoIcons.location)),
              ),
            ]),
            const FormSection(
              title: 'Rooms',
              hint: 'Rooms and beds are edited on the Rooms page. The room '
                  'count here updates by itself.',
              children: [],
            ),
            if (widget.onDelete != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    style: TextButton.styleFrom(
                        foregroundColor: AppTheme.errorColor),
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onDelete!();
                    },
                    icon: const Icon(CupertinoIcons.trash),
                    label: const Text('Delete building'),
                  ),
                ),
              ),
          ],
        );
      });
}
