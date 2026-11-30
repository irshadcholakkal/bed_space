import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/billing_snapshot.dart';
import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../screens/rooms_screen.dart' show naturalCompare;
import '../theme/app_theme.dart';
import 'form_sheet.dart';
import 'returning_tenant_picker.dart';

/// Move a tenant into a free bed or unit.
void showAddTenantForm(
  BuildContext context, {
  String? buildingId,
  String? roomId,
  String? bedId,
  double? rent,
  TenantModel? returningTenant,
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
              rent: rent,
              returningTenant: returningTenant)));
}

String ordinalDay(int day) {
  if (day >= 11 && day <= 13) return '${day}th';
  return switch (day % 10) {
    1 => '${day}st',
    2 => '${day}nd',
    3 => '${day}rd',
    _ => '${day}th',
  };
}

String _amountText(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(2);

/// The add-tenant form. Public for tests.
///
/// Order follows how owners think about it: which bed, who, how much, when.
class AddTenantForm extends StatefulWidget {
  final String? buildingId;
  final String? roomId;
  final String? bedId;
  final double? rent;
  final TenantModel? returningTenant;
  const AddTenantForm({
    super.key,
    this.buildingId,
    this.roomId,
    this.bedId,
    this.rent,
    this.returningTenant,
  });

  @override
  State<AddTenantForm> createState() => _AddTenantFormState();
}

class _AddTenantFormState extends State<AddTenantForm> {
  late final _name =
      TextEditingController(text: widget.returningTenant?.tenantName);
  late final _phone =
      TextEditingController(text: widget.returningTenant?.phone);
  late String? _customerId = widget.returningTenant?.customerKey;
  late final _rent = TextEditingController(
      text: widget.rent == null ? '' : _amountText(widget.rent!));
  final _advance = TextEditingController();
  final _discount = TextEditingController();
  final _firstRent = TextEditingController();
  late String? _buildingId = widget.buildingId;
  late String? _roomId = widget.roomId;
  late String? _bedId = widget.bedId;
  DateTime _joining = DateUtils.dateOnly(DateTime.now());
  late int _dueDay = _joining.day;
  bool _paidNow = false;

  /// The owner edited the first-payment amount, so stop suggesting one.
  bool _firstRentEdited = false;
  String? _error;

  @override
  void dispose() {
    for (final controller in [
      _name,
      _phone,
      _rent,
      _advance,
      _discount,
      _firstRent
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _clearError() {
    if (_error != null) setState(() => _error = null);
  }

  Future<void> _useSavedCustomer(List<TenantModel> tenants) async {
    final tenant = await pickReturningTenant(context, tenants);
    if (!mounted || tenant == null) return;
    setState(() {
      _name.text = tenant.tenantName;
      _phone.text = tenant.phone;
      _customerId = tenant.customerKey;
      _error = null;
    });
  }

  void _clearSavedCustomer() => setState(() {
        _customerId = null;
        _name.clear();
        _phone.clear();
        _error = null;
      });

  /// Rent owed for the move-in month (prorated when they join mid-month).
  double? _firstMonthRent() {
    final rent = parseMoney(_rent.text);
    if (rent == null || rent <= 0) return null;
    final value = BillingSnapshot.rentForMonth(
        TenantModel(
            tenantName: '',
            phone: '',
            buildingId: '',
            roomId: '',
            bedId: '',
            rentAmount: rent,
            advanceAmount: 0,
            joiningDate: _joining,
            rentDueDay: _dueDay,
            active: true,
            monthlyDiscount: parseMoney(_discount.text) ?? 0),
        DateTime(_joining.year, _joining.month));
    return (value * 100).roundToDouble() / 100;
  }

  void _suggestFirstRent() {
    if (_firstRentEdited) return;
    final amount = _firstMonthRent();
    _firstRent.text = amount == null ? '' : _amountText(amount);
  }

  void _chooseBed(RoomModel room, BedModel bed) => setState(() {
        _buildingId = room.buildingId;
        _roomId = room.roomId;
        _bedId = bed.bedId;
        _rent.text = _amountText(bedRent(room, bed));
        _suggestFirstRent();
        _error = null;
      });

  void _save() {
    String? problem;
    final rent = parseMoney(_rent.text);
    final advance =
        _advance.text.trim().isEmpty ? 0.0 : parseMoney(_advance.text);
    final firstRent = _paidNow ? parseMoney(_firstRent.text) : 0.0;
    final discount =
        _discount.text.trim().isEmpty ? 0.0 : parseMoney(_discount.text);
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    if (_bedId == null || _roomId == null || _buildingId == null) {
      problem = 'Choose the bed or unit they will rent.';
    } else if (_name.text.trim().isEmpty) {
      problem = "Enter the tenant's name.";
    } else if (_phone.text.trim().isNotEmpty && digits.length < 7) {
      problem = 'Check the phone number, or leave it empty.';
    } else if (rent == null || rent == 0) {
      problem = 'Enter the monthly rent.';
    } else if (advance == null) {
      problem = 'Enter a valid deposit amount, or leave it empty.';
    } else if (discount == null || discount < 0 || discount >= rent) {
      problem = 'The monthly discount must be less than the rent.';
    } else if (firstRent == null || (_paidNow && firstRent == 0)) {
      problem = 'Enter the rent received now, or switch it off.';
    }
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    context.read<ManagementBloc>().add(AddTenant(
        TenantModel(
          customerId: _customerId,
          tenantName: _name.text.trim(),
          phone: _phone.text.trim(),
          buildingId: _buildingId!,
          roomId: _roomId!,
          bedId: _bedId!,
          rentAmount: rent!,
          advanceAmount: advance!,
          joiningDate: _joining,
          rentDueDay: _dueDay,
          active: true,
          monthlyDiscount: discount!,
        ),
        firstRent: firstRent!));
    final messenger = ScaffoldMessenger.maybeOf(context);
    Navigator.pop(context);
    messenger
        ?.showSnackBar(SnackBar(content: Text('${_name.text.trim()} added.')));
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        final data = state is ManagementLoaded ? state : null;
        final buildings = data?.buildings ?? const <BuildingModel>[];
        final rooms = data?.rooms ?? <RoomModel>[];
        final beds = data?.beds ?? <BedModel>[];
        final tenants = data?.tenants ?? const <TenantModel>[];
        final occupied = {
          for (final tenant in tenants)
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
        final room =
            rooms.where((value) => value.roomId == _roomId).firstOrNull;
        final bed = beds.where((value) => value.bedId == _bedId).firstOrNull;
        final building = buildings
            .where((value) => value.buildingId == room?.buildingId)
            .firstOrNull;
        final rent = parseMoney(_rent.text);
        final chosen = room != null && bed != null;

        final summary = !chosen
            ? null
            : '${_name.text.trim().isEmpty ? 'New tenant' : _name.text.trim()} → '
                '${bedLabel(room, bed, bedsOf(room.roomId))}, ${room.displayName(rooms)}'
                ' · from ${DateFormat('d MMM').format(_joining)}'
                '${rent == null || rent == 0 ? '' : ' · ${formatMoney(rent)}/month, due on the ${ordinalDay(_dueDay)}'}';

        return FormSheet(
          title: 'Add tenant',
          subtitle: 'Choose a free bed, then fill in their details.',
          summary: summary,
          error: _error,
          actionLabel: 'Add tenant',
          onAction: _save,
          children: [
            FormSection(
              title: '1 · Bed',
              children: [
                if (chosen)
                  ChosenBedCard(
                    title: bedLabel(room, bed, bedsOf(room.roomId)),
                    place: [
                      room.displayName(rooms),
                      if (building != null) building.buildingName,
                    ].join(' · '),
                    price: formatMoney(bedRent(room, bed)),
                    onChange: () => setState(() {
                      _roomId = null;
                      _bedId = null;
                    }),
                  )
                else
                  ...freeBedPicker(
                    buildings: buildings,
                    rooms: rooms,
                    bedsOf: bedsOf,
                    free: free,
                    buildingId: _buildingId,
                    selectedBedId: _bedId,
                    onBuilding: (id) => setState(() {
                      _buildingId = id;
                      _roomId = null;
                      _bedId = null;
                    }),
                    onBed: _chooseBed,
                  ),
              ],
            ),
            FormSection(title: '2 · Tenant', children: [
              if (tenants.any((tenant) => !tenant.active))
                OutlinedButton.icon(
                  onPressed: () => _useSavedCustomer(tenants),
                  icon: const Icon(CupertinoIcons.person_crop_circle),
                  label: const Text('Use saved customer'),
                ),
              if (_customerId != null)
                TextButton(
                  onPressed: _clearSavedCustomer,
                  child: const Text('Clear saved customer'),
                ),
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
                textInputAction: TextInputAction.next,
                onChanged: (_) => _clearError(),
                decoration: const InputDecoration(
                    labelText: 'Phone (WhatsApp)',
                    hintText: '+971 50 123 4567',
                    helperText: 'Optional · used for reminders and receipts',
                    prefixIcon: Icon(CupertinoIcons.phone)),
              ),
            ]),
            FormSection(title: '3 · Rent', children: [
              MoneyField(
                  controller: _rent,
                  label: 'Monthly rent',
                  helper: chosen && rent != bedRent(room, bed)
                      ? 'Bed price is ${formatMoney(bedRent(room, bed))}'
                      : null,
                  onChanged: (_) => setState(() {
                        _suggestFirstRent();
                        _error = null;
                      })),
              MoneyField(
                  controller: _advance,
                  label: 'Deposit (advance)',
                  helper: 'Optional · held until they move out',
                  onChanged: (_) => _clearError()),
              MoneyField(
                  controller: _discount,
                  label: 'Monthly discount',
                  helper: discountHelper(rent, _discount.text),
                  onChanged: (_) => setState(() {
                        _suggestFirstRent();
                        _error = null;
                      })),
            ]),
            FormSection(title: '4 · Dates', children: [
              QuickDateField(
                label: 'Moves in',
                value: _joining,
                shortcuts: const {0: 'Today', 1: 'Tomorrow'},
                firstDate: DateTime(2020),
                lastDate: DateTime.now().add(const Duration(days: 180)),
                onChanged: (date) => setState(() {
                  _joining = date;
                  _dueDay = date.day;
                  _suggestFirstRent();
                }),
              ),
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
                        value: day,
                        child: Text(day == _joining.day
                            ? 'the ${ordinalDay(day)} (move-in day)'
                            : 'the ${ordinalDay(day)}')),
                ],
                onChanged: (value) =>
                    setState(() => _dueDay = value ?? _dueDay),
              ),
            ]),
            FormSection(title: '5 · Payment', children: [
              _FirstPayment(
                on: _paidNow,
                month: DateFormat('MMMM').format(_joining),
                prorated: (_firstMonthRent() ?? 0) < (rent ?? 0),
                controller: _firstRent,
                onToggle: (value) => setState(() {
                  _paidNow = value;
                  if (value) _suggestFirstRent();
                  _error = null;
                }),
                onEdited: () {
                  _firstRentEdited = true;
                  _clearError();
                },
              ),
            ]),
          ],
        );
      });
}

/// Free beds grouped by room, so one tap picks the bed and its price.
/// [buildingId] limits the list to one building; [selectedBedId] is shown
/// as chosen.
List<Widget> freeBedPicker({
  required List<BuildingModel> buildings,
  required List<RoomModel> rooms,
  required List<BedModel> Function(String?) bedsOf,
  required bool Function(BedModel) free,
  required String? buildingId,
  required String? selectedBedId,
  required ValueChanged<String> onBuilding,
  required void Function(RoomModel room, BedModel bed) onBed,

  /// Extra words on a bed chip, e.g. "free from 5 Dec".
  String? Function(BedModel bed)? bedNote,
}) {
  final openRooms = rooms
      .where((room) =>
          !room.isFlat &&
          room.buildingId == buildingId &&
          room.isAvailable(rooms) &&
          bedsOf(room.roomId).any(free))
      .toList()
    ..sort(
        (a, b) => naturalCompare(a.displayName(rooms), b.displayName(rooms)));
  int freeIn(String id) => rooms
      .where((room) =>
          !room.isFlat && room.buildingId == id && room.isAvailable(rooms))
      .expand((room) => bedsOf(room.roomId))
      .where(free)
      .length;

  return [
    if (buildings.length > 1)
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final building in buildings)
          ChoiceChip(
            key: ValueKey('building-${building.buildingId}'),
            label: Text(
                '${building.buildingName} · ${freeIn(building.buildingId!)} free'),
            selected: building.buildingId == buildingId,
            onSelected: (_) => onBuilding(building.buildingId!),
          ),
      ]),
    if (buildings.isEmpty)
      const FormNote('Add a building and rooms first, then add tenants.')
    else if (buildingId == null)
      const FormNote('Choose a building to see its free beds.', muted: true)
    else if (openRooms.isEmpty)
      const FormNote('No free beds or units in this building right now.')
    else
      for (final room in openRooms)
        RoomBedsCard(
          title: room.displayName(rooms),
          freeCount: bedsOf(room.roomId).where(free).length,
          children: [
            for (final bed in bedsOf(room.roomId).where(free))
              ChoiceChip(
                key: ValueKey('bed-${bed.bedId}'),
                label: Text('${bedLabel(room, bed, bedsOf(room.roomId))} · '
                    '${formatMoney(bedRent(room, bed))}'
                    '${bedNote?.call(bed) == null ? '' : ' · ${bedNote!(bed)}'}'),
                selected: bed.bedId == selectedBedId,
                onSelected: (_) => onBed(room, bed),
              ),
          ],
        ),
  ];
}

String bedLabel(RoomModel room, BedModel bed, List<BedModel> roomBeds) {
  if (room.isWholeUnit) return room.roomType.label;
  final number = roomBeds
          .where((other) => other.bedType == bed.bedType)
          .toList()
          .indexOf(bed) +
      1;
  return '${bed.bedType == BedType.lower ? 'Lower' : 'Upper'} bed $number';
}

double bedRent(RoomModel room, BedModel bed) =>
    bed.bedType == BedType.lower ? room.lowerBedRent : room.upperBedRent;

/// The bed that was picked, with a way back to the list.
class ChosenBedCard extends StatelessWidget {
  final String title;
  final String place;
  final String price;
  final VoidCallback onChange;
  final String changeLabel;
  const ChosenBedCard(
      {super.key,
      required this.title,
      required this.place,
      required this.price,
      required this.onChange,
      this.changeLabel = 'Change'});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 4, 10),
        decoration: BoxDecoration(
          color: AppTheme.primaryColor.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppTheme.primaryColor),
        ),
        child: Row(children: [
          const Icon(CupertinoIcons.bed_double_fill,
              color: AppTheme.primaryColor),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('$title · $price',
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: AppTheme.textColor)),
              const SizedBox(height: 2),
              Text(place,
                  style: const TextStyle(
                      fontSize: 13, color: AppTheme.secondaryTextColor)),
            ]),
          ),
          TextButton(onPressed: onChange, child: Text(changeLabel)),
        ]),
      );
}

/// One room's free beds.
class RoomBedsCard extends StatelessWidget {
  final String title;
  final int freeCount;
  final List<Widget> children;
  const RoomBedsCard(
      {super.key,
      required this.title,
      required this.freeCount,
      required this.children});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE6E6E6)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Text(title,
                  style: const TextStyle(
                      fontWeight: FontWeight.w700, color: AppTheme.textColor)),
            ),
            Text('$freeCount free',
                style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.successColor)),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: children),
        ]),
      );
}

/// "Received first rent now" with the amount owed for the move-in month.
class _FirstPayment extends StatelessWidget {
  final bool on;
  final String month;
  final bool prorated;
  final TextEditingController controller;
  final ValueChanged<bool> onToggle;
  final VoidCallback onEdited;
  const _FirstPayment(
      {required this.on,
      required this.month,
      required this.prorated,
      required this.controller,
      required this.onToggle,
      required this.onEdited});

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        SwitchListTile.adaptive(
          contentPadding: EdgeInsets.zero,
          value: on,
          onChanged: onToggle,
          title: const Text('Received rent now'),
          subtitle: Text(on
              ? 'Saved as $month rent. It shows as paid in Financials.'
              : 'Leave off if they will pay later.'),
        ),
        if (on)
          MoneyField(
            controller: controller,
            label: '$month rent received',
            helper: prorated ? 'Prorated from the move-in day' : null,
            onChanged: (_) => onEdited(),
          ),
      ]);
}

class FormNote extends StatelessWidget {
  final String text;
  final bool muted;
  const FormNote(this.text, {super.key, this.muted = false});
  @override
  Widget build(BuildContext context) {
    final color = muted ? AppTheme.secondaryTextColor : AppTheme.errorColor;
    return Row(children: [
      Icon(CupertinoIcons.info, size: 16, color: color),
      const SizedBox(width: 8),
      Expanded(child: Text(text, style: TextStyle(color: color, fontSize: 13))),
    ]);
  }
}
