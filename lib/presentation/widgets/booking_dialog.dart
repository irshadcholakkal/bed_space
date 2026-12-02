import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/booking_model.dart';
import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../../data/repositories/management_repository.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'add_tenant_form.dart'
    show ChosenBedCard, FormNote, bedLabel, bedRent, freeBedPicker, ordinalDay;
import 'error_info.dart';
import 'form_sheet.dart';
import 'returning_tenant_picker.dart';

/// Reserve a bed for someone moving in later. [bedId] preselects a bed
/// (from a room or a free-bed card).
Future<void> showBookingDialog(BuildContext context, {String? bedId}) async {
  final bloc = context.read<ManagementBloc>();
  final repository = context.read<ManagementRepository>();
  await showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: _BookingForm(repository: repository, bedId: bedId)));
}

/// When an occupied bed frees up: the last scheduled checkout on it, or
/// null when it is free now. Beds that never free up are not bookable.
DateTime? bedFreeFrom(ManagementLoaded state, BedModel bed) {
  final occupants = state.tenants
      .where((tenant) => tenant.active && tenant.bedId == bed.bedId);
  if (occupants.isEmpty) return null;
  return occupants
      .map((tenant) => BookingModel.day(tenant.checkoutDate!))
      .reduce((a, b) => a.isAfter(b) ? a : b);
}

/// Bookable for [moveIn]: not reserved by another booking than [ignore], in
/// an open room, and empty by then (any tenant checks out on or before it).
bool bedBookable(ManagementLoaded state, BedModel bed, DateTime moveIn,
    {String? ignore}) {
  if (bed.bedId == null ||
      state.bookings.any((booking) =>
          booking.bedId == bed.bedId &&
          booking.bookingId != ignore &&
          booking.status == BookingStatus.reserved)) {
    return false;
  }
  if (!state.rooms.any(
      (room) => room.roomId == bed.roomId && room.isAvailable(state.rooms))) {
    return false;
  }
  final occupants = state.tenants
      .where((tenant) => tenant.active && tenant.bedId == bed.bedId);
  if (occupants.isEmpty) return bed.status == BedStatus.vacant;
  return occupants.every((tenant) =>
      tenant.checkoutDate != null &&
      !BookingModel.day(tenant.checkoutDate!).isAfter(moveIn));
}

/// Move a reserved booking to another date, bed or rent.
Future<void> showChangeBookingDialog(
    BuildContext context, BookingModel booking) async {
  final bloc = context.read<ManagementBloc>();
  final repository = context.read<ManagementRepository>();
  await showFormSheet<void>(
      context,
      (_) => BlocProvider.value(
          value: bloc,
          child: _ChangeBookingForm(repository: repository, booking: booking)));
}

class _ChangeBookingForm extends StatefulWidget {
  final ManagementRepository repository;
  final BookingModel booking;
  const _ChangeBookingForm({required this.repository, required this.booking});
  @override
  State<_ChangeBookingForm> createState() => _ChangeBookingFormState();
}

class _ChangeBookingFormState extends State<_ChangeBookingForm> {
  late DateTime _moveIn = _initialMoveIn;
  late String? _bedId = widget.booking.bedId;
  late String? _buildingId = widget.booking.buildingId;
  late int _dueDay = widget.booking.rentDueDay;
  late bool _dueDayEdited =
      widget.booking.rentDueDay != widget.booking.moveInDate.day;
  late final _rent =
      TextEditingController(text: _amount(widget.booking.rentAmount));
  String? _error;
  bool _saving = false;

  /// A past-dated reservation can only move to today or later.
  DateTime get _initialMoveIn {
    final today = BookingModel.day(DateTime.now());
    final booked = BookingModel.day(widget.booking.moveInDate);
    return booked.isBefore(today) ? today : booked;
  }

  @override
  void dispose() {
    _rent.dispose();
    super.dispose();
  }

  void _setMoveIn(DateTime date) => setState(() {
        _moveIn = BookingModel.day(date);
        if (!_dueDayEdited) _dueDay = _moveIn.day;
        _error = null;
      });

  Future<void> _save(BedModel? bed, RoomModel? room, List<BedModel> roomBeds,
      List<RoomModel> rooms) async {
    final rent = parseMoney(_rent.text);
    final problem = bed == null || room == null
        ? 'Choose a bed that is free on ${DateFormat('d MMM').format(_moveIn)}.'
        : rent == null || rent <= 0
            ? 'Enter the monthly rent.'
            : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.changeBooking(widget.booking.bookingId,
          moveInDate: _moveIn,
          bedId: bed!.bedId!,
          rentAmount: rent!,
          rentDueDay: _dueDay);
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context);
      messenger?.showSnackBar(SnackBar(
          content: Text('${widget.booking.tenantName} now moves into '
              '${bedLabel(room!, bed, roomBeds)}, ${room.displayName(rooms)} '
              'on ${DateFormat('d MMM').format(_moveIn)}.')));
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
        if (state is! ManagementLoaded) {
          return const FormSheet(
            title: 'Change booking',
            actionLabel: 'Save changes',
            onAction: null,
            children: [
              Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          );
        }
        final booking = widget.booking;
        final buildings = state.buildings;
        final rooms = state.rooms;
        List<BedModel> bedsOf(String? roomId) =>
            state.beds.where((bed) => bed.roomId == roomId).toList();
        bool free(BedModel bed) =>
            bedBookable(state, bed, _moveIn, ignore: booking.bookingId);

        final candidate = state.beds
            .where((bed) => bed.bedId == _bedId && free(bed))
            .firstOrNull;
        final room = candidate == null
            ? null
            : rooms.where((r) => r.roomId == candidate.roomId).firstOrNull;
        final bed = room == null ? null : candidate;
        final building = buildings
            .where((b) => b.buildingId == room?.buildingId)
            .cast<BuildingModel?>()
            .firstOrNull;
        final lostBed = _bedId != null && bed == null;
        final freeFrom = bed == null ? null : bedFreeFrom(state, bed);
        final roomBeds = bedsOf(room?.roomId);
        final day = DateFormat('d MMM');
        final rent = parseMoney(_rent.text);
        final changed = bed != null &&
            (bed.bedId != booking.bedId ||
                _moveIn != BookingModel.day(booking.moveInDate) ||
                rent != booking.rentAmount ||
                _dueDay != booking.rentDueDay);

        return FormSheet(
          title: 'Change booking',
          subtitle: '${booking.tenantName} · booked for '
              '${day.format(booking.moveInDate)}',
          summary: bed == null
              ? null
              : '${booking.tenantName} → ${bedLabel(room!, bed, roomBeds)}, '
                  '${room.displayName(rooms)} · moves in ${day.format(_moveIn)}',
          error: _error,
          busy: _saving,
          busyLabel: 'Saving…',
          actionLabel: 'Save changes',
          onAction: changed ? () => _save(bed, room, roomBeds, rooms) : null,
          children: [
            FormSection(
              title: '1 · Move-in date',
              hint: 'Beds are shown free if they are empty by this day.',
              children: [
                QuickDateField(
                  label: 'Moves in',
                  value: _moveIn,
                  shortcuts: const {0: 'Today', 1: 'Tomorrow', 7: 'In a week'},
                  firstDate: BookingModel.day(DateTime.now()),
                  lastDate: DateTime(DateTime.now().year + 5, 12, 31),
                  onChanged: _setMoveIn,
                ),
              ],
            ),
            FormSection(
              title: '2 · Bed',
              children: [
                if (bed != null) ...[
                  ChosenBedCard(
                    title: bedLabel(room!, bed, roomBeds),
                    place: [
                      room.displayName(rooms),
                      if (building != null) building.buildingName,
                    ].join(' · '),
                    price: formatMoney(bedRent(room, bed)),
                    onChange:
                        _saving ? () {} : () => setState(() => _bedId = null),
                  ),
                  if (freeFrom != null)
                    FormNote(
                        'Someone lives here until ${day.format(freeFrom)}. '
                        'They stay checked in until you confirm their '
                        'checkout.',
                        muted: true),
                ] else ...[
                  if (lostBed)
                    FormNote('That bed is not free on ${day.format(_moveIn)}. '
                        'Pick another bed or a later date.'),
                  ...freeBedPicker(
                    buildings: buildings,
                    rooms: rooms,
                    bedsOf: bedsOf,
                    free: free,
                    buildingId: _buildingId,
                    selectedBedId: _bedId,
                    bedNote: (b) {
                      final from = bedFreeFrom(state, b);
                      return from == null ? null : 'free ${day.format(from)}';
                    },
                    onBuilding: (id) => setState(() {
                      _buildingId = id;
                      _bedId = null;
                    }),
                    onBed: (room, bed) => setState(() {
                      _bedId = bed.bedId;
                      _buildingId = room.buildingId;
                      _error = null;
                    }),
                  ),
                ],
              ],
            ),
            FormSection(title: '3 · Rent', children: [
              MoneyField(
                controller: _rent,
                enabled: !_saving,
                label: 'Monthly rent',
                helper: bed != null && rent != bedRent(room!, bed)
                    ? 'Bed price is ${formatMoney(bedRent(room, bed))}'
                    : null,
                onChanged: (_) => setState(() => _error = null),
              ),
              DropdownButtonFormField<int>(
                key: ValueKey('change-due/$_dueDay'),
                initialValue: _dueDay,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Rent due every month on',
                    prefixIcon: Icon(CupertinoIcons.bell)),
                items: [
                  for (var d = 1; d <= 31; d++)
                    DropdownMenuItem(
                        value: d,
                        child: Text(d == _moveIn.day
                            ? 'the ${ordinalDay(d)} (move-in day)'
                            : 'the ${ordinalDay(d)}')),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _dueDay = value ?? _dueDay;
                          _dueDayEdited = true;
                        }),
              ),
              if (booking.rentPaid > 0)
                FormNote(
                    'The ${formatMoney(booking.rentPaid)} rent already paid '
                    'counts toward ${DateFormat('MMMM yyyy').format(_moveIn)}.',
                    muted: true),
            ]),
          ],
        );
      });
}

class _BookingForm extends StatefulWidget {
  final ManagementRepository repository;
  final String? bedId;
  const _BookingForm({required this.repository, this.bedId});
  @override
  State<_BookingForm> createState() => _BookingFormState();
}

String _amount(double value) => value == value.roundToDouble()
    ? value.toStringAsFixed(0)
    : value.toStringAsFixed(2);

class _BookingFormState extends State<_BookingForm> {
  final _name = TextEditingController();
  final _phone = TextEditingController();
  String? _customerId;
  final _rent = TextEditingController();
  final _advance = TextEditingController();
  final _rentPaid = TextEditingController();
  late String? _bedId = widget.bedId;
  String? _buildingId;
  DateTime _moveIn = BookingModel.day(DateTime.now());
  late int _dueDay = _moveIn.day;
  bool _dueDayEdited = false;
  DateTime _paidDate = BookingModel.day(DateTime.now());
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final data = context.read<ManagementBloc>().state;
    if (data is ManagementLoaded && _bedId != null) {
      final bed = data.beds.where((bed) => bed.bedId == _bedId).firstOrNull;
      final room =
          data.rooms.where((room) => room.roomId == bed?.roomId).firstOrNull;
      if (bed != null && room != null) {
        _rent.text = _amount(bedRent(room, bed));
        _buildingId = room.buildingId;
      }
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _phone, _rent, _advance, _rentPaid]) {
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

  DateTime? _freeFrom(ManagementLoaded state, BedModel bed) =>
      bedFreeFrom(state, bed);

  bool _bookable(ManagementLoaded state, BedModel bed) =>
      bedBookable(state, bed, _moveIn);

  void _setMoveIn(DateTime date) => setState(() {
        _moveIn = BookingModel.day(date);
        if (!_dueDayEdited) _dueDay = _moveIn.day;
        _error = null;
      });

  Future<void> _save(ManagementLoaded state, BedModel? bed, RoomModel? room,
      List<BedModel> roomBeds) async {
    final rent = parseMoney(_rent.text);
    final advance =
        _advance.text.trim().isEmpty ? 0.0 : parseMoney(_advance.text);
    final paid =
        _rentPaid.text.trim().isEmpty ? 0.0 : parseMoney(_rentPaid.text);
    final digits = _phone.text.replaceAll(RegExp(r'\D'), '');
    final problem = bed == null || room == null
        ? 'Choose the bed or unit to reserve.'
        : _name.text.trim().isEmpty
            ? "Enter the guest's name."
            : digits.length < 7
                ? 'Enter a phone number so you can reach them.'
                : rent == null || rent <= 0
                    ? 'Enter the monthly rent.'
                    : advance == null
                        ? 'Enter a valid deposit, or leave it empty.'
                        : paid == null
                            ? 'Enter a valid rent amount, or leave it empty.'
                            : null;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.repository.addBooking(BookingModel(
          bookingId: const Uuid().v4(),
          customerId: _customerId,
          tenantName: _name.text.trim(),
          phone: _phone.text.trim(),
          buildingId: room!.buildingId,
          roomId: bed!.roomId,
          bedId: bed.bedId!,
          moveInDate: _moveIn,
          rentAmount: rent!,
          advanceAmount: advance!,
          rentPaid: paid!,
          paymentDate: _paidDate,
          rentDueDay: _dueDay));
      if (!mounted) return;
      final messenger = ScaffoldMessenger.maybeOf(context);
      Navigator.pop(context);
      messenger?.showSnackBar(SnackBar(
          content: Text('${bedLabel(room, bed, roomBeds)} reserved for '
              '${_name.text.trim()} from '
              '${DateFormat('d MMM').format(_moveIn)}.')));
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
        if (state is! ManagementLoaded) {
          return const FormSheet(
            title: 'Book a bed',
            actionLabel: 'Reserve bed',
            onAction: null,
            children: [
              Padding(
                padding: EdgeInsets.all(32),
                child: Center(child: CircularProgressIndicator()),
              ),
            ],
          );
        }
        final buildings = state.buildings;
        final rooms = state.rooms;
        List<BedModel> bedsOf(String? roomId) =>
            state.beds.where((bed) => bed.roomId == roomId).toList();
        bool free(BedModel bed) => _bookable(state, bed);

        if (_buildingId == null && buildings.length == 1) {
          _buildingId = buildings.first.buildingId;
        }
        final candidate = state.beds
            .where((bed) => bed.bedId == _bedId && free(bed))
            .firstOrNull;
        final room = candidate == null
            ? null
            : rooms.where((r) => r.roomId == candidate.roomId).firstOrNull;
        final bed = room == null ? null : candidate;
        final building = buildings
            .where((b) => b.buildingId == room?.buildingId)
            .cast<BuildingModel?>()
            .firstOrNull;
        // A preselected bed that is not free on this date.
        final lostBed = _bedId != null && bed == null;
        final freeFrom = bed == null ? null : _freeFrom(state, bed);
        final roomBeds = bedsOf(room?.roomId);

        final rent = parseMoney(_rent.text);
        final paid = parseMoney(_rentPaid.text) ?? 0;
        final day = DateFormat('d MMM');
        final summary = bed == null
            ? null
            : '${_name.text.trim().isEmpty ? 'Guest' : _name.text.trim()} → '
                '${bedLabel(room!, bed, roomBeds)}, ${room.displayName(rooms)}'
                ' · moves in ${day.format(_moveIn)}'
                '${rent == null || rent == 0 ? '' : ' · ${formatMoney(rent)}/month'}';

        return FormSheet(
          title: 'Book a bed',
          subtitle: 'Reserve a bed for someone moving in later.',
          summary: summary,
          error: _error,
          busy: _saving,
          busyLabel: 'Reserving…',
          actionLabel: 'Reserve bed',
          onAction: () => _save(state, bed, room, roomBeds),
          children: [
            FormSection(
              title: '1 · Move-in date',
              hint: 'Beds are shown free if they are empty by this day.',
              children: [
                QuickDateField(
                  label: 'Moves in',
                  value: _moveIn,
                  shortcuts: const {0: 'Today', 1: 'Tomorrow', 7: 'In a week'},
                  firstDate: BookingModel.day(DateTime.now()),
                  lastDate: DateTime(DateTime.now().year + 5, 12, 31),
                  onChanged: _setMoveIn,
                ),
              ],
            ),
            FormSection(
              title: '2 · Bed',
              children: [
                if (bed != null) ...[
                  ChosenBedCard(
                    title: bedLabel(room!, bed, roomBeds),
                    place: [
                      room.displayName(rooms),
                      if (building != null) building.buildingName,
                    ].join(' · '),
                    price: formatMoney(bedRent(room, bed)),
                    onChange:
                        _saving ? () {} : () => setState(() => _bedId = null),
                  ),
                  if (freeFrom != null)
                    FormNote(
                        'Someone lives here until ${day.format(freeFrom)}. '
                        'They stay checked in until you confirm their '
                        'checkout.',
                        muted: true),
                ] else ...[
                  if (lostBed)
                    FormNote('That bed is not free on ${day.format(_moveIn)}. '
                        'Pick another bed or a later date.'),
                  ...freeBedPicker(
                    buildings: buildings,
                    rooms: rooms,
                    bedsOf: bedsOf,
                    free: free,
                    buildingId: _buildingId,
                    selectedBedId: _bedId,
                    bedNote: (b) {
                      final from = _freeFrom(state, b);
                      return from == null ? null : 'free ${day.format(from)}';
                    },
                    onBuilding: (id) => setState(() {
                      _buildingId = id;
                      _bedId = null;
                    }),
                    onBed: (room, bed) => setState(() {
                      _bedId = bed.bedId;
                      _buildingId = room.buildingId;
                      _rent.text = _amount(bedRent(room, bed));
                      _error = null;
                    }),
                  ),
                ],
              ],
            ),
            FormSection(title: '3 · Guest', children: [
              if (state.tenants.any((tenant) => !tenant.active))
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton.icon(
                    onPressed:
                        _saving ? null : () => _useSavedCustomer(state.tenants),
                    icon: const Icon(CupertinoIcons.person),
                    label: const Text('Use saved customer'),
                  ),
                ),
              if (_customerId != null)
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: TextButton(
                    onPressed: _saving ? null : _clearSavedCustomer,
                    child: const Text('Clear saved customer'),
                  ),
                ),
              TextField(
                controller: _name,
                enabled: !_saving,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.next,
                onChanged: (_) => setState(() => _error = null),
                decoration: const InputDecoration(
                    labelText: 'Full name',
                    prefixIcon: Icon(CupertinoIcons.person)),
              ),
              TextField(
                controller: _phone,
                enabled: !_saving,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                onChanged: (_) => _clearError(),
                decoration: const InputDecoration(
                    labelText: 'Phone (WhatsApp)',
                    hintText: '+971 50 123 4567',
                    prefixIcon: Icon(CupertinoIcons.phone)),
              ),
            ]),
            FormSection(title: '4 · Rent', children: [
              MoneyField(
                controller: _rent,
                enabled: !_saving,
                label: 'Monthly rent',
                helper: bed != null && rent != bedRent(room!, bed)
                    ? 'Bed price is ${formatMoney(bedRent(room, bed))}'
                    : null,
                onChanged: (_) => setState(() => _error = null),
              ),
              DropdownButtonFormField<int>(
                key: ValueKey('due/$_dueDay'),
                initialValue: _dueDay,
                isExpanded: true,
                decoration: const InputDecoration(
                    labelText: 'Rent due every month on',
                    prefixIcon: Icon(CupertinoIcons.bell)),
                items: [
                  for (var d = 1; d <= 31; d++)
                    DropdownMenuItem(
                        value: d,
                        child: Text(d == _moveIn.day
                            ? 'the ${ordinalDay(d)} (move-in day)'
                            : 'the ${ordinalDay(d)}')),
                ],
                onChanged: _saving
                    ? null
                    : (value) => setState(() {
                          _dueDay = value ?? _dueDay;
                          _dueDayEdited = true;
                        }),
              ),
            ]),
            FormSection(
              title: '5 · Received now',
              hint: 'Optional. Leave empty if they will pay on arrival.',
              children: [
                MoneyField(
                  controller: _advance,
                  enabled: !_saving,
                  label: 'Deposit (advance)',
                  helper: 'Held until they move out',
                  onChanged: (_) => _clearError(),
                ),
                MoneyField(
                  controller: _rentPaid,
                  enabled: !_saving,
                  label: '${DateFormat('MMMM').format(_moveIn)} rent',
                  helper: 'Rent for the move-in month, paid in advance',
                  onChanged: (_) => setState(() => _error = null),
                ),
                if (paid > 0)
                  QuickDateField(
                    label: 'Paid on',
                    value: _paidDate,
                    shortcuts: const {0: 'Today', -1: 'Yesterday'},
                    firstDate: DateTime(2000),
                    lastDate: BookingModel.day(DateTime.now()),
                    onChanged: (date) => setState(() => _paidDate = date),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const Row(children: [
              Icon(CupertinoIcons.info,
                  size: 14, color: AppTheme.secondaryTextColor),
              SizedBox(width: 6),
              Expanded(
                child: Text(
                    'On the move-in day, tap Check in on their booking in '
                    'Bed bookings to make them a tenant.',
                    style: TextStyle(
                        fontSize: 12, color: AppTheme.secondaryTextColor)),
              ),
            ]),
          ],
        );
      });
}
