import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/building_model.dart';
import '../../data/models/expense_model.dart';
import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import '../screens/rooms_screen.dart' show naturalCompare;
import '../theme/app_theme.dart';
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

/// Categories people record by hand, with an example of each. Refunds are
/// created at check-out.
const _categories = [
  (ExpenseType.rent, CupertinoIcons.house, 'Rent you pay the landlord'),
  (ExpenseType.sewa, CupertinoIcons.bolt, 'Electricity and water bill'),
  (ExpenseType.maintenance, CupertinoIcons.wrench, 'Repairs, AC, plumbing'),
  (ExpenseType.internet, CupertinoIcons.wifi, 'Wi-Fi and internet'),
  (ExpenseType.cleaning, CupertinoIcons.sparkles, 'Cleaning and supplies'),
  (ExpenseType.other, CupertinoIcons.ellipsis_circle, 'Anything else'),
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
  bool _changingSpace = false;
  ExpenseType _type = ExpenseType.maintenance;
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  String? _error;

  /// What "Save and add another" just saved, shown until the next entry.
  String? _added;
  int _addedCount = 0;

  /// The amount text filled in from the space's landlord rent, so it can be
  /// replaced or cleared without touching an amount typed by hand.
  String? _filledRent;

  /// With the Rent category, fills the amount from the chosen space's monthly
  /// rent (set when editing the flat or room). A typed amount is kept.
  void _fillRent(List<RoomModel> rooms) {
    final typedByHand =
        _amount.text.isNotEmpty && _amount.text != _filledRent;
    if (typedByHand) return;
    final space = rooms.where((room) => room.roomId == _roomId).firstOrNull;
    final rent = _type == ExpenseType.rent ? space?.monthlyRent ?? 0 : 0.0;
    if (rent > 0) {
      final text = rent == rent.roundToDouble()
          ? rent.toStringAsFixed(0)
          : rent.toStringAsFixed(2);
      _amount.text = text;
      _filledRent = text;
    } else if (_filledRent != null) {
      _amount.clear();
      _filledRent = null;
    }
  }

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

  /// Saves the expense. Returns a short description, or null when invalid.
  String? _record(List<RoomModel> rooms) {
    final amount = parseMoney(_amount.text);
    if (amount == null || amount == 0) {
      setState(() => _error = 'Enter the amount.');
      return null;
    }
    if (_roomId == null) {
      setState(() => _error = 'Choose the flat, room or space this was for.');
      return null;
    }
    context.read<ManagementBloc>().add(AddExpense(ExpenseModel(
          id: '',
          roomId: _roomId!,
          expenseType: _type,
          amount: amount,
          date: _date,
          description: _note.text.trim(),
        )));
    final space = rooms.where((room) => room.roomId == _roomId).firstOrNull;
    return '${formatMoney(amount)} ${_categoryName(_type)}'
        '${space == null ? '' : ' for ${space.displayName(rooms)}'}';
  }

  void _save(List<RoomModel> rooms) {
    final saved = _record(rooms);
    if (saved == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    final total = _addedCount + 1;
    messenger?.showSnackBar(SnackBar(
        content: Text(
            total == 1 ? 'Expense added: $saved.' : '$total expenses added.')));
  }

  /// Keeps the space, category and date for the next bill.
  void _saveAndContinue(List<RoomModel> rooms) {
    final saved = _record(rooms);
    if (saved == null) return;
    setState(() {
      _added = 'Added $saved. Enter the next one.';
      _addedCount++;
      _amount.clear();
      _filledRent = null;
      _note.clear();
      _error = null;
    });
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final buildings = data?.buildings ?? const <BuildingModel>[];
        final rooms = data?.rooms ?? <RoomModel>[];
        final chosen =
            rooms.where((room) => room.roomId == _roomId).firstOrNull;
        _buildingId ??= chosen?.buildingId ??
            (buildings.length == 1 ? buildings.first.buildingId : null);
        final spaces = _spaces(rooms, _buildingId);
        final amount = parseMoney(_amount.text);
        final building = buildings
            .where((value) => value.buildingId == chosen?.buildingId)
            .firstOrNull;

        return FormSheet(
          title: 'Add expense',
          subtitle: 'A bill or cost for a flat, room or space.',
          summary: chosen == null || amount == null || amount == 0
              ? _added
              : '${formatMoney(amount)} · ${_categoryName(_type)} · '
                  '${chosen.displayName(rooms)} · '
                  '${DateFormat('d MMM yyyy').format(_date)}',
          error: _error,
          actionLabel: _addedCount == 0 ? 'Add expense' : 'Add and finish',
          onAction: () => _save(rooms),
          secondaryLabel: 'Save and add another',
          onSecondary: () => _saveAndContinue(rooms),
          children: [
            FormSection(
                title: 'How much',
                hint: _filledRent != null && _amount.text == _filledRent
                    ? 'Filled in from this ${chosen?.isFlat == true ? 'flat' : 'space'}\'s monthly rent. Change it if this payment differs.'
                    : null,
                children: [
              MoneyField(
                  controller: _amount,
                  label: 'Amount',
                  onChanged: (_) => setState(() {
                        _error = null;
                        _added = null;
                      })),
            ]),
            FormSection(
                title: 'Category',
                hint: _categories.firstWhere((c) => c.$1 == _type).$3,
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final (type, icon, _) in _categories)
                      ChoiceChip(
                        key: ValueKey('category-${type.name}'),
                        avatar: Icon(icon, size: 16),
                        label: Text(_categoryName(type)),
                        selected: _type == type,
                        onSelected: (_) => setState(() {
                          _type = type;
                          _fillRent(rooms);
                        }),
                      ),
                  ]),
                ]),
            FormSection(
                title: 'For',
                hint: chosen?.isFlat == true
                    ? 'A flat\'s expenses count towards every room in it.'
                    : null,
                children: [
                  if (chosen != null && !_changingSpace)
                    _ChosenSpace(
                      title: chosen.displayName(rooms),
                      place: building?.buildingName,
                      isFlat: chosen.isFlat,
                      onChange: () => setState(() => _changingSpace = true),
                    )
                  else ...[
                    if (buildings.length > 1)
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final value in buildings)
                          ChoiceChip(
                            key: ValueKey('building-${value.buildingId}'),
                            label: Text(value.buildingName),
                            selected: value.buildingId == _buildingId,
                            onSelected: (_) => setState(() {
                              _buildingId = value.buildingId;
                              _roomId = null;
                              _error = null;
                              _fillRent(rooms);
                            }),
                          ),
                      ]),
                    if (_buildingId != null)
                      _spacePicker(spaces, rooms)
                    else if (buildings.isEmpty)
                      const Text('Add a building and rooms first.',
                          style: TextStyle(color: AppTheme.errorColor)),
                  ],
                ]),
            FormSection(title: 'When', children: [
              QuickDateField(
                label: 'Paid on',
                value: _date,
                shortcuts: const {0: 'Today', -1: 'Yesterday'},
                firstDate: DateTime(2020),
                lastDate: DateTime.now().add(const Duration(days: 365)),
                onChanged: (date) => setState(() => _date = date),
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

  Widget _spacePicker(List<RoomModel> spaces, List<RoomModel> rooms) =>
      DropdownButtonFormField<String>(
        key: ValueKey('space/$_buildingId/$_roomId'),
        initialValue:
            spaces.any((room) => room.roomId == _roomId) ? _roomId : null,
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
            Text(room.displayName(rooms), overflow: TextOverflow.ellipsis),
        ],
        items: [
          for (final room in spaces)
            DropdownMenuItem(
              value: room.roomId,
              child: Padding(
                padding: EdgeInsets.only(left: room.isSubroom ? 20 : 0),
                child: Row(children: [
                  Icon(
                      room.isFlat
                          ? CupertinoIcons.building_2_fill
                          : room.isSubroom
                              ? CupertinoIcons.arrow_turn_down_right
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
          _changingSpace = false;
          _error = null;
          _fillRent(rooms);
        }),
      );
}

/// The space the expense is for, with a way to pick another.
class _ChosenSpace extends StatelessWidget {
  final String title;
  final String? place;
  final bool isFlat;
  final VoidCallback onChange;
  const _ChosenSpace(
      {required this.title,
      required this.place,
      required this.isFlat,
      required this.onChange});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(
          color: AppTheme.primaryColor.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.primaryColor),
        ),
        child: Row(children: [
          Icon(
              isFlat
                  ? CupertinoIcons.building_2_fill
                  : Icons.meeting_room_outlined,
              color: AppTheme.primaryColor),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: AppTheme.textColor)),
              if (place != null)
                Text(place!,
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.secondaryTextColor)),
            ]),
          ),
          TextButton(onPressed: onChange, child: const Text('Change')),
        ]),
      );
}
