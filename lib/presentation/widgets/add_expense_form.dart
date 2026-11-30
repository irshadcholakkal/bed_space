import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/expense_model.dart';
import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import '../screens/rooms_screen.dart' show naturalCompare;
import 'form_sheet.dart';

/// Record an expense against a flat, room or other space. With [roomId] the
/// space is already chosen.
void showAddExpenseForm(BuildContext context, {String? roomId}) {
  final bloc = context.read<ManagementBloc>();
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc, child: AddExpenseForm(roomId: roomId)));
}

/// Categories people record by hand. Refunds are created at check-out.
const _categories = [
  (ExpenseType.rent, CupertinoIcons.house),
  (ExpenseType.sewa, CupertinoIcons.bolt),
  (ExpenseType.maintenance, CupertinoIcons.wrench),
  (ExpenseType.internet, CupertinoIcons.wifi),
  (ExpenseType.cleaning, CupertinoIcons.sparkles),
  (ExpenseType.other, CupertinoIcons.ellipsis_circle),
];

String _categoryName(ExpenseType type) =>
    ExpenseModel(roomId: '', expenseType: type, amount: 0, date: DateTime(2000))
        .categoryName;

/// The add-expense form. Public for tests.
class AddExpenseForm extends StatefulWidget {
  final String? roomId;
  const AddExpenseForm({super.key, this.roomId});

  @override
  State<AddExpenseForm> createState() => _AddExpenseFormState();
}

class _AddExpenseFormState extends State<AddExpenseForm> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String? _buildingId;
  late String? _roomId = widget.roomId;
  ExpenseType _type = ExpenseType.maintenance;
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  String? _error;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  /// Spaces of a building in reading order: each flat or main room followed
  /// by the spaces inside it.
  List<RoomModel> _spaces(List<RoomModel> rooms, String? buildingId) {
    final inBuilding =
        rooms.where((room) => room.buildingId == buildingId).toList();
    int order(RoomModel a, RoomModel b) =>
        naturalCompare(a.roomNumber, b.roomNumber);
    final tops = inBuilding.where((room) => !room.isSubroom).toList()
      ..sort(order);
    return [
      for (final top in tops) ...[
        top,
        ...inBuilding.where((room) => room.parentRoomId == top.roomId).toList()
          ..sort(order),
      ],
      // Spaces whose parent is missing still get listed.
      ...inBuilding.where((room) =>
          room.isSubroom &&
          !tops.any((top) => top.roomId == room.parentRoomId)),
    ];
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
        context: context,
        initialDate: _date,
        firstDate: DateTime(2020),
        lastDate: DateTime.now().add(const Duration(days: 365)));
    if (picked != null) setState(() => _date = picked);
  }

  void _save() {
    if (_roomId == null) {
      setState(() => _error = 'Choose the flat, room or space this was for.');
      return;
    }
    final amount = parseMoney(_amount.text);
    if (amount == null || amount == 0) {
      setState(() => _error = 'Enter the amount.');
      return;
    }
    context.read<ManagementBloc>().add(AddExpense(ExpenseModel(
          id: '',
          roomId: _roomId!,
          expenseType: _type,
          amount: amount,
          date: _date,
          description: _note.text.trim(),
        )));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(const SnackBar(content: Text('Expense added.')));
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final buildings = data?.buildings ?? const [];
        final rooms = data?.rooms ?? <RoomModel>[];
        final chosen =
            rooms.where((room) => room.roomId == _roomId).firstOrNull;
        _buildingId ??= chosen?.buildingId ??
            (buildings.length == 1 ? buildings.first.buildingId : null);
        final spaces = _spaces(rooms, _buildingId);
        final amount = parseMoney(_amount.text);

        return FormSheet(
          title: 'Add expense',
          subtitle: 'Costs for a flat, room or space.',
          summary: chosen == null || amount == null || amount == 0
              ? null
              : '${formatMoney(amount)} · ${_categoryName(_type)} · '
                  '${chosen.displayName(rooms)} · '
                  '${DateFormat('d MMM yyyy').format(_date)}',
          error: _error,
          actionLabel: 'Add expense',
          onAction: _save,
          children: [
            FormSection(
                title: 'For',
                hint: 'A flat\'s expenses count towards every room in it.',
                children: [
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
                      _error = null;
                    }),
                  ),
                  if (_buildingId != null)
                    DropdownButtonFormField<String>(
                      key: ValueKey('space/$_buildingId/$_roomId'),
                      initialValue: spaces.any((room) => room.roomId == _roomId)
                          ? _roomId
                          : null,
                      isExpanded: true,
                      itemHeight: null,
                      hint: Text(spaces.isEmpty
                          ? 'No rooms in this building yet'
                          : 'Choose a flat, room or space'),
                      decoration: const InputDecoration(
                          labelText: 'Flat, room or space',
                          prefixIcon: Icon(CupertinoIcons.rectangle_split_3x1)),
                      selectedItemBuilder: (_) => [
                        for (final room in spaces)
                          Text(room.displayName(rooms),
                              overflow: TextOverflow.ellipsis),
                      ],
                      items: [
                        for (final room in spaces)
                          DropdownMenuItem(
                            value: room.roomId,
                            child: Padding(
                              padding: EdgeInsets.only(
                                  left: room.isSubroom ? 20 : 0),
                              child: Row(children: [
                                Icon(
                                    room.isFlat
                                        ? CupertinoIcons.building_2_fill
                                        : room.isSubroom
                                            ? CupertinoIcons
                                                .arrow_turn_down_right
                                            : Icons.meeting_room_outlined,
                                    size: 16),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(
                                        room.isSubroom
                                            ? room.displayName([room])
                                            : room.displayName(rooms),
                                        softWrap: true)),
                              ]),
                            ),
                          ),
                      ],
                      onChanged: (value) => setState(() {
                        _roomId = value;
                        _error = null;
                      }),
                    ),
                ]),
            FormSection(title: 'Category', children: [
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final (type, icon) in _categories)
                  ChoiceChip(
                    key: ValueKey('category-${type.name}'),
                    avatar: Icon(icon, size: 16),
                    label: Text(_categoryName(type)),
                    selected: _type == type,
                    onSelected: (_) => setState(() => _type = type),
                  ),
              ]),
            ]),
            FormSection(title: 'Details', children: [
              MoneyField(
                  controller: _amount,
                  label: 'Amount',
                  onChanged: (_) => setState(() => _error = null)),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: const InputDecoration(
                      labelText: 'Date',
                      prefixIcon: Icon(CupertinoIcons.calendar)),
                  child: Text(DateFormat('d MMM yyyy').format(_date)),
                ),
              ),
              TextField(
                controller: _note,
                textCapitalization: TextCapitalization.sentences,
                maxLines: 2,
                minLines: 1,
                decoration: const InputDecoration(
                    labelText: 'Note',
                    hintText: 'e.g. AC repair, November bill',
                    helperText: 'Optional'),
              ),
            ]),
          ],
        );
      });
}
