import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/building_model.dart';
import '../blocs/management/management_bloc.dart';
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
