import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'add_tenant_form.dart';
import 'form_sheet.dart';

/// Edit a tenant's details, rent, due day, or move them to another bed.
void showEditTenantForm(BuildContext context, TenantModel tenant) {
  final bloc = context.read<ManagementBloc>();
  bloc
    ..add(const LoadBuildings())
    ..add(const LoadRooms());
  showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc, child: EditTenantForm(tenant: tenant)));
}

String _amount(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(2);

/// The edit-tenant form. Public for tests.
class EditTenantForm extends StatefulWidget {
  final TenantModel tenant;
  const EditTenantForm({super.key, required this.tenant});

  @override
  State<EditTenantForm> createState() => _EditTenantFormState();
}

class _EditTenantFormState extends State<EditTenantForm> {
  TenantModel get _old => widget.tenant;
  late final _name = TextEditingController(text: _old.tenantName);
  late final _phone = TextEditingController(text: _old.phone);
  late final _rent = TextEditingController(text: _amount(_old.rentAmount));
  late final _advance = TextEditingController(
      text: _old.advanceAmount == 0 ? '' : _amount(_old.advanceAmount));
  late final _discount = TextEditingController(
      text: _old.monthlyDiscount == 0 ? '' : _amount(_old.monthlyDiscount));
  late String _buildingId = _old.buildingId;
  late String _roomId = _old.roomId;
  late String _bedId = _old.bedId;
  late int _dueDay = _old.rentDueDay.clamp(1, 31);
  late DateTime _joining = DateUtils.dateOnly(_old.joiningDate);

  /// The bed list is open (moving to another bed).
  bool _moving = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [_name, _phone, _rent, _advance, _discount]) {
      controller.dispose();
    }
    super.dispose();
  }

  bool get _moved => _bedId != _old.bedId;

  /// What will change, in plain words; empty when nothing did.
  List<String> _changes(String Function(String roomId) roomName) {
    final rent = parseMoney(_rent.text);
    final advance =
        _advance.text.trim().isEmpty ? 0.0 : parseMoney(_advance.text);
    return [
      if (_name.text.trim() != _old.tenantName) 'name',
      if (_phone.text.trim() != _old.phone) 'phone',
      if (_moved) 'moves to ${roomName(_roomId)}',
      if (rent != null && rent != _old.rentAmount)
        'rent ${formatMoney(_old.rentAmount)} → ${formatMoney(rent)}',
      if (advance != null && advance != _old.advanceAmount) 'deposit',
      if ((parseMoney(_discount.text) ?? 0) != _old.monthlyDiscount)
        'monthly discount',
      if (_dueDay != _old.rentDueDay) 'due on the ${ordinalDay(_dueDay)}',
      if (!DateUtils.isSameDay(_joining, _old.joiningDate)) 'move-in date',
    ];
  }

  void _save() {
    final rent = parseMoney(_rent.text);
    final advance =
        _advance.text.trim().isEmpty ? 0.0 : parseMoney(_advance.text);
    final discount =
        _discount.text.trim().isEmpty ? 0.0 : parseMoney(_discount.text);
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    final problem = _name.text.trim().isEmpty
        ? "Enter the tenant's name."
        : _phone.text.trim().isNotEmpty && digits.length < 7
            ? 'Check the phone number, or leave it empty.'
            : rent == null || rent == 0
                ? 'Enter the monthly rent.'
                : advance == null
                    ? 'Enter a valid deposit amount, or leave it empty.'
                    : discount == null || discount < 0 || discount >= rent
                        ? 'The monthly discount must be less than the rent.'
                        : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    context.read<ManagementBloc>().add(UpdateTenant(_old.copyWith(
          tenantName: _name.text.trim(),
          phone: _phone.text.trim(),
          buildingId: _buildingId,
          roomId: _roomId,
          bedId: _bedId,
          rentAmount: rent,
          advanceAmount: advance,
          rentDueDay: _dueDay,
          joiningDate: _joining,
          monthlyDiscount: discount,
        )));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger?.showSnackBar(SnackBar(
        content: Text(_moved
            ? '${_name.text.trim()} moved and saved.'
            : 'Changes saved.')));
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final buildings = data?.buildings ?? const <BuildingModel>[];
        final rooms = data?.rooms ?? <RoomModel>[];
        final beds = data?.beds ?? <BedModel>[];
        // Beds of other active tenants are taken; this tenant's own is not.
        final taken = {
          for (final other in data?.tenants ?? const <TenantModel>[])
            if (other.active && other.tenantId != _old.tenantId) other.bedId
        };
        bool free(BedModel bed) =>
            bed.bedId != _old.bedId &&
            bed.status == BedStatus.vacant &&
            !(data?.reservedBedIds.contains(bed.bedId) ?? false) &&
            !taken.contains(bed.bedId);
        List<BedModel> bedsOf(String? roomId) =>
            beds.where((bed) => bed.roomId == roomId).toList();
        String roomName(String roomId) =>
            rooms
                .where((room) => room.roomId == roomId)
                .firstOrNull
                ?.displayName(rooms) ??
            'another room';
        String place(RoomModel? room) => [
              room?.displayName(rooms) ?? 'Room not found',
              ...buildings
                  .where((b) => b.buildingId == room?.buildingId)
                  .map((b) => b.buildingName),
            ].join(' · ');

        final room = rooms.where((r) => r.roomId == _roomId).firstOrNull;
        final bed = beds.where((b) => b.bedId == _bedId).firstOrNull;
        final oldRoom = rooms.where((r) => r.roomId == _old.roomId).firstOrNull;
        final oldBed = beds.where((b) => b.bedId == _old.bedId).firstOrNull;
        final rent = parseMoney(_rent.text);
        final price = room != null && bed != null ? bedRent(room, bed) : null;
        final changes = _changes(roomName);

        String bedTitle(RoomModel? r, BedModel? b) => r != null && b != null
            ? bedLabel(r, b, bedsOf(r.roomId))
            : 'Current bed';

        return FormSheet(
          title: 'Edit tenant',
          subtitle: _old.active
              ? 'Since ${DateFormat('d MMM yyyy').format(_old.joiningDate)}'
              : 'Checked out',
          summary: changes.isEmpty
              ? 'No changes yet.'
              : 'Changes: ${changes.join(' · ')}',
          error: _error,
          actionLabel: 'Save changes',
          onAction: changes.isEmpty ? null : _save,
          children: [
            FormSection(title: 'Tenant', children: [
              TextField(
                controller: _name,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Full name',
                    prefixIcon: Icon(CupertinoIcons.person)),
              ),
              TextField(
                controller: _phone,
                keyboardType: TextInputType.phone,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Phone (WhatsApp)',
                    hintText: '+971 50 123 4567',
                    prefixIcon: Icon(CupertinoIcons.phone)),
              ),
            ]),
            FormSection(
              title: 'Bed',
              hint: _moved
                  ? 'Moving from ${bedTitle(oldRoom, oldBed)}, '
                      '${oldRoom?.displayName(rooms) ?? 'their room'}. '
                      'The old bed becomes free.'
                  : null,
              children: [
                if (!_moving)
                  ChosenBedCard(
                    key: const ValueKey('current-bed'),
                    title: bedTitle(room, bed),
                    place: place(room),
                    price: price == null ? '' : formatMoney(price),
                    changeLabel: _moved ? 'Change' : 'Move',
                    onChange: () => setState(() => _moving = true),
                  )
                else ...[
                  Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        const Text('Choose the new bed',
                            style: TextStyle(
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textColor)),
                        TextButton(
                          onPressed: () => setState(() {
                            // Back to where they are now.
                            _moving = false;
                            _buildingId = _old.buildingId;
                            _roomId = _old.roomId;
                            _bedId = _old.bedId;
                          }),
                          child: const Text('Keep current bed'),
                        ),
                      ]),
                  ...freeBedPicker(
                    buildings: buildings,
                    rooms: rooms,
                    bedsOf: bedsOf,
                    free: free,
                    buildingId: _buildingId,
                    selectedBedId: _bedId,
                    onBuilding: (id) => setState(() => _buildingId = id),
                    onBed: (newRoom, newBed) => setState(() {
                      _buildingId = newRoom.buildingId;
                      _roomId = newRoom.roomId!;
                      _bedId = newBed.bedId!;
                      _moving = false;
                      _error = null;
                    }),
                  ),
                ],
              ],
            ),
            FormSection(title: 'Rent', children: [
              MoneyField(
                  controller: _rent,
                  label: 'Monthly rent',
                  helper: _moved && price != null && rent != price
                      ? 'The new bed is ${formatMoney(price)}. '
                          'Their rent stays the same unless you change it.'
                      : null,
                  onChanged: (_) => setState(() => _error = null)),
              if (_moved && price != null && rent != price)
                Align(
                  alignment: Alignment.centerLeft,
                  child: ActionChip(
                    avatar: const Icon(CupertinoIcons.arrow_right_arrow_left,
                        size: 16),
                    label: Text('Use new bed price ${formatMoney(price)}'),
                    onPressed: () =>
                        setState(() => _rent.text = _amount(price)),
                  ),
                ),
              MoneyField(
                  controller: _advance,
                  label: 'Deposit (advance)',
                  helper: 'Optional · held until they move out',
                  onChanged: (_) => setState(() => _error = null)),
              MoneyField(
                  controller: _discount,
                  label: 'Monthly discount',
                  helper: discountHelper(rent, _discount.text),
                  onChanged: (_) => setState(() => _error = null)),
              DropdownButtonFormField<int>(
                key: ValueKey('due/$_dueDay'),
                initialValue: _dueDay,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Rent due every month on',
                    prefixIcon: Icon(CupertinoIcons.bell)),
                items: [
                  for (var day = 1; day <= 31; day++)
                    DropdownMenuItem(
                        value: day, child: Text('the ${ordinalDay(day)}')),
                ],
                onChanged: (value) =>
                    setState(() => _dueDay = value ?? _dueDay),
              ),
            ]),
            FormSection(
              title: 'Move-in date',
              hint: 'Used for the first month\'s prorated rent.',
              children: [
                QuickDateField(
                  label: 'Moved in',
                  value: _joining,
                  shortcuts: const {},
                  firstDate: DateTime(2015),
                  lastDate: DateTime.now().add(const Duration(days: 180)),
                  onChanged: (date) => setState(() => _joining = date),
                ),
              ],
            ),
          ],
        );
      });
}
