import '../widgets/room_edit_sheet.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../data/models/bed_model.dart';
import '../../data/models/room_model.dart';
import '../blocs/management/management_bloc.dart';
import 'property_portfolio_screen.dart';
import '../widgets/room_detail_sheet.dart';
import '../blocs/room/room_bloc.dart';
import '../theme/app_theme.dart';
import 'buildings_management_screen.dart';
import '../widgets/add_room_dialog.dart';
import '../widgets/available_space_card.dart';
import 'tenants_management_screen.dart';
import '../widgets/refresh_workspace.dart';
import '../widgets/page_status.dart';

enum _RoomFilter { all, available, unavailable, full, noBeds, rooms, subrooms }

/// Bed types offered in the Available view.
enum _BedKind { any, lower, upper, unit }

/// Orders "Room 2" before "Room 10" by comparing digit runs as numbers.
@visibleForTesting
int naturalCompare(String a, String b) {
  final pattern = RegExp(r'(\d+)|(\D+)');
  final x = pattern.allMatches(a.toLowerCase()).map((m) => m[0]!).toList();
  final y = pattern.allMatches(b.toLowerCase()).map((m) => m[0]!).toList();
  for (var i = 0; i < x.length && i < y.length; i++) {
    final nx = int.tryParse(x[i]), ny = int.tryParse(y[i]);
    final order =
        nx != null && ny != null ? nx.compareTo(ny) : x[i].compareTo(y[i]);
    if (order != 0) return order;
  }
  return x.length.compareTo(y.length);
}

class RoomsScreen extends StatefulWidget {
  final String? buildingId;
  final String? roomId;
  final String? period;

  /// Opens with this filter chip selected, e.g. "available".
  final String? filter;
  const RoomsScreen(
      {super.key, this.buildingId, this.roomId, this.period, this.filter});
  @override
  State<RoomsScreen> createState() => _RoomsScreenState();
}

class _RoomsScreenState extends State<RoomsScreen> {
  static const _ink = AppTheme.textColor;
  static const _muted = AppTheme.secondaryTextColor;
  static const _line = Color(0xFFEBEBEB);
  static const _booked = Color(0xFFB7791F);
  final _search = TextEditingController();
  late _RoomFilter _filter = _RoomFilter.values
          .where((value) => value.name == widget.filter)
          .firstOrNull ??
      _RoomFilter.all;
  final _expandedRooms = <String>{};
  _BedKind _bedKind = _BedKind.any;

  Widget _statusPill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(999)),
        child: Text(label,
            style: TextStyle(
                color: color, fontSize: 12, fontWeight: FontWeight.w600)),
      );

  /// Occupied, booked and vacant beds as one segmented bar.
  Widget _occupancyBar(int occupied, int booked, int total,
      {bool usable = true}) {
    Widget part(int count, Color color) => count == 0
        ? const SizedBox.shrink()
        : Expanded(flex: count, child: ColoredBox(color: color));
    return ClipRRect(
      borderRadius: BorderRadius.circular(3),
      child: SizedBox(
          height: 6,
          child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            part(occupied, _ink.withValues(alpha: .75)),
            part(booked, _booked),
            part(
                total - occupied - booked,
                usable
                    ? AppTheme.secondaryColor.withValues(alpha: .35)
                    : _line),
          ])),
    );
  }

  Widget _roomCard(BuildContext context, RoomModel room, ManagementLoaded state,
      List<BedModel> Function(RoomModel) beds, int Function(RoomModel) vacant,
      {List<RoomModel> children = const [], bool nested = false}) {
    final roomBeds = beds(room);
    final isAvailable = room.isAvailable(state.rooms);
    final available = isAvailable ? vacant(room) : 0;
    final occupied =
        roomBeds.where((bed) => bed.status == BedStatus.occupied).length;
    final booked = roomBeds
        .where((bed) =>
            bed.status != BedStatus.occupied &&
            state.reservedBedIds.contains(bed.bedId))
        .length;
    final lower = roomBeds
        .where((bed) =>
            bed.bedType == BedType.lower &&
            bed.status == BedStatus.vacant &&
            !state.reservedBedIds.contains(bed.bedId) &&
            !state.tenants
                .any((tenant) => tenant.active && tenant.bedId == bed.bedId))
        .length;
    final (status, statusColor) = !isAvailable
        ? ('Unavailable', AppTheme.errorColor)
        : roomBeds.isEmpty
            ? (
                room.isFlat
                    ? 'Empty'
                    : room.isWholeUnit
                        ? 'No unit'
                        : 'No beds',
                _muted
              )
            : available > 0
                ? ('Available', AppTheme.secondaryColor)
                : booked > 0
                    ? ('Reserved', _booked)
                    : ('Full', _muted);
    final expanded = _expandedRooms.contains(room.roomId);
    final facts = [
      '$occupied occupied',
      if (booked > 0) '$booked booked',
      if (available > 0 && !room.isWholeUnit)
        'Lower $lower · Upper ${available - lower} vacant',
    ];
    return Padding(
      key: ValueKey('room-card-${room.roomId}'),
      padding: EdgeInsets.only(bottom: nested ? 8 : 0),
      child: Material(
        color: nested ? const Color(0xFFFAFAFA) : Colors.white,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: _line)),
        clipBehavior: Clip.antiAlias,
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => room.isFlat
                ? setState(() => expanded
                    ? _expandedRooms.remove(room.roomId)
                    : _expandedRooms.add(room.roomId!))
                : showRoomDetailBottomSheet(
                    context,
                    RoomWithStats(
                        room: room,
                        vacantLowerBeds: lower,
                        vacantUpperBeds:
                            available > lower ? available - lower : 0)),
            child: Padding(
                padding: EdgeInsets.fromLTRB(16, nested ? 10 : 14, 4, 14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Icon(
                            room.isFlat
                                ? CupertinoIcons.house
                                : room.isSubroom
                                    ? CupertinoIcons.arrow_turn_down_right
                                    : Icons.meeting_room_outlined,
                            size: 20,
                            color: _muted),
                        const SizedBox(width: 10),
                        Expanded(
                            child: Text(room.displayName(state.rooms),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontSize: nested ? 14 : 16,
                                    fontWeight: FontWeight.w600,
                                    color: _ink))),
                        const SizedBox(width: 8),
                        Flexible(child: _statusPill(status, statusColor)),
                        PopupMenuButton<String>(
                            tooltip: 'Room options',
                            icon: const Icon(CupertinoIcons.ellipsis_vertical,
                                size: 20),
                            onSelected: (action) {
                              if (action == 'edit') {
                                showRoomEditSheet(context, room);
                                return;
                              }
                              if (action == 'subroom') {
                                showAddRoomDialog(context, parentRoom: room);
                                return;
                              }
                              context
                                  .push(Uri(path: '/rooms', queryParameters: {
                                'building': room.buildingId,
                                'room': room.roomId ?? '',
                                if (widget.period != null)
                                  'period': widget.period!
                              }).toString());
                            },
                            itemBuilder: (_) => [
                                  const PopupMenuItem(
                                      value: 'details', child: Text('Details')),
                                  PopupMenuItem(
                                      value: 'edit',
                                      child: Text(room.isFlat
                                          ? 'Edit flat'
                                          : 'Edit room, beds & rent')),
                                  if (!room.isSubroom)
                                    PopupMenuItem(
                                        value: 'subroom',
                                        child: Text(room.isFlat
                                            ? 'Add room to flat'
                                            : 'Add subroom')),
                                ]),
                      ]),
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (roomBeds.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                _occupancyBar(occupied, booked, roomBeds.length,
                                    usable: isAvailable),
                              ],
                              const SizedBox(height: 10),
                              Text(
                                  room.isFlat
                                      ? '$available / ${roomBeds.length} beds and units available'
                                      : '$available / ${roomBeds.length} ${room.rentalUnitLabel}s available',
                                  style: TextStyle(
                                      color: available > 0
                                          ? AppTheme.secondaryColor
                                          : _ink,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600)),
                              const SizedBox(height: 2),
                              Text(facts.join('  ·  '),
                                  style: const TextStyle(
                                      color: _muted, fontSize: 12)),
                            ]),
                      ),
                    ])),
          ),
          if (children.isNotEmpty) ...[
            const Divider(height: 1, color: _line),
            Tooltip(
              message: expanded ? 'Collapse subrooms' : 'Expand subrooms',
              child: TextButton(
                  style: TextButton.styleFrom(
                      foregroundColor: _ink,
                      textStyle:
                          const TextStyle(decoration: TextDecoration.none),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      alignment: Alignment.centerLeft,
                      shape: const RoundedRectangleBorder()),
                  onPressed: () => setState(() {
                        if (expanded) {
                          _expandedRooms.remove(room.roomId);
                        } else {
                          _expandedRooms.add(room.roomId!);
                        }
                      }),
                  child: Row(children: [
                    Text(
                        room.isFlat
                            ? '${children.length} ${children.length == 1 ? 'space' : 'spaces'} inside'
                            : '${children.length} ${children.length == 1 ? 'subroom' : 'subrooms'}',
                        style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w500)),
                    const Spacer(),
                    Icon(expanded ? Icons.expand_less : Icons.expand_more,
                        size: 20),
                  ])),
            ),
            if (expanded)
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                  child: Column(children: [
                    for (final child in children)
                      _roomCard(context, child, state, beds, vacant,
                          nested: true),
                  ])),
          ],
        ]),
      ),
    );
  }

  Widget _summary(int vacantBeds, int occupiedBeds, int bookedBeds) {
    Widget tile(String value, String label, Color color) => Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _line)),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(value,
                  style: TextStyle(
                      color: color, fontSize: 20, fontWeight: FontWeight.w700)),
              Text(label, style: const TextStyle(color: _muted, fontSize: 12)),
            ]),
          ),
        );
    return Row(children: [
      tile('$vacantBeds', 'Vacant beds', AppTheme.secondaryColor),
      const SizedBox(width: 10),
      tile('$occupiedBeds', 'Occupied', _ink),
      const SizedBox(width: 10),
      tile('$bookedBeds', 'Booked', _booked),
    ]);
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _addRoom() => showAddRoomDialog(context);

  @override
  Widget build(BuildContext context) {
    if (widget.roomId != null || widget.buildingId != null) {
      return PropertyPortfolioScreen(
          buildingId: widget.buildingId,
          roomId: widget.roomId,
          period: widget.period);
    }
    return Theme(
        data: AppTheme.theme,
        child: Scaffold(
            backgroundColor: const Color(0xFFF7F7F7),
            appBar: AppBar(
                backgroundColor: const Color(0xFFF7F7F7),
                title: const Text('Rooms'),
                actions: [
                  PopupMenuButton<String>(
                    tooltip: 'Add building, room or tenant',
                    icon: const Icon(CupertinoIcons.ellipsis_vertical),
                    onSelected: (action) {
                      switch (action) {
                        case 'bookings':
                          context.push('/bookings');
                        case 'building':
                          BuildingsManagementScreen.showAddBuildingDialog(
                              context);
                        case 'flat':
                          showAddRoomDialog(context,
                              initialType: RoomType.flat);
                        case 'room':
                          _addRoom();
                        case 'tenant':
                          TenantsManagementScreen.showAddTenantDialog(context);
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                          value: 'bookings', child: Text('Bed bookings')),
                      PopupMenuDivider(),
                      PopupMenuItem(
                          value: 'building', child: Text('Add building')),
                      PopupMenuItem(value: 'flat', child: Text('Add flat')),
                      PopupMenuItem(value: 'room', child: Text('Add room')),
                      PopupMenuItem(value: 'tenant', child: Text('Add tenant')),
                    ],
                  ),
                ]),
            floatingActionButton: FloatingActionButton.extended(
                onPressed: _addRoom,
                backgroundColor: AppTheme.primaryColor,
                foregroundColor: Colors.white,
                icon: const Icon(CupertinoIcons.add),
                label: const Text('Add room')),
            body: SafeArea(child: BlocBuilder<ManagementBloc, ManagementState>(
                builder: (context, state) {
              if (state is! ManagementLoaded) {
                return const SkeletonList();
              }
              if (state.isLoading && state.rooms.isEmpty) {
                return const SkeletonList();
              }
              final buildingNames = {
                for (final building in state.buildings)
                  building.buildingId: building.buildingName
              };
              final reservedBedIds = state.reservedBedIds;
              final occupiedBedIds = state.tenants
                  .where((tenant) => tenant.active)
                  .map((tenant) => tenant.bedId)
                  .toSet();
              final bedsByRoom = <String, List<BedModel>>{};
              for (final bed in state.beds) {
                bedsByRoom.putIfAbsent(bed.roomId, () => []).add(bed);
              }
              List<BedModel> ownBeds(RoomModel room) =>
                  bedsByRoom[room.roomId] ?? [];
              List<BedModel> beds(RoomModel room) => !room.isFlat
                  ? ownBeds(room)
                  : [
                      for (final child in state.rooms)
                        if (child.parentRoomId == room.roomId &&
                            child.isAvailable(state.rooms))
                          ...ownBeds(child)
                    ];
              bool free(BedModel bed) =>
                  bed.status == BedStatus.vacant &&
                  !reservedBedIds.contains(bed.bedId) &&
                  !occupiedBedIds.contains(bed.bedId);
              int vacant(RoomModel room) => beds(room).where(free).length;
              bool matches(RoomModel room, _RoomFilter filter) =>
                  switch (filter) {
                    _RoomFilter.all => true,
                    _RoomFilter.available => !room.isFlat &&
                        room.isAvailable(state.rooms) &&
                        vacant(room) > 0,
                    _RoomFilter.unavailable => !room.isAvailable(state.rooms),
                    _RoomFilter.full => room.isAvailable(state.rooms) &&
                        beds(room).isNotEmpty &&
                        vacant(room) == 0,
                    _RoomFilter.noBeds => beds(room).isEmpty,
                    _RoomFilter.rooms => !room.isSubroom,
                    _RoomFilter.subrooms => room.isSubroom,
                  };
              String building(RoomModel room) =>
                  buildingNames[room.buildingId] ?? 'Unknown building';
              final query = _search.text.trim().toLowerCase();
              final candidates = state.rooms
                  .where((room) =>
                      query.isEmpty ||
                      '${room.displayName(state.rooms)} ${buildingNames[room.buildingId] ?? ''}'
                          .toLowerCase()
                          .contains(query))
                  .toList()
                ..sort((a, b) {
                  final order = building(a).compareTo(building(b));
                  return order != 0
                      ? order
                      : naturalCompare(a.displayName(state.rooms),
                          b.displayName(state.rooms));
                });
              final filtered =
                  candidates.where((room) => matches(room, _filter)).toList();
              final visibleIds = filtered.map((room) => room.roomId).toSet();
              final cards = filtered
                  .where((room) =>
                      !room.isSubroom ||
                      !visibleIds.contains(room.parentRoomId))
                  .toList();
              final groups = <String, List<RoomModel>>{};
              for (final room in cards) {
                groups.putIfAbsent(building(room), () => []).add(room);
              }
              final availableMode = _filter == _RoomFilter.available;
              bool kindMatches(RoomModel room, BedModel bed) =>
                  switch (_bedKind) {
                    _BedKind.any => true,
                    _BedKind.unit => room.isWholeUnit,
                    _BedKind.lower =>
                      !room.isWholeUnit && bed.bedType == BedType.lower,
                    _BedKind.upper =>
                      !room.isWholeUnit && bed.bedType == BedType.upper,
                  };
              List<BedModel> freeIn(RoomModel room) =>
                  room.isFlat || !room.isAvailable(state.rooms)
                      ? const []
                      : ownBeds(room)
                          .where((bed) => free(bed) && kindMatches(room, bed))
                          .toList();
              final spaces = availableMode
                  ? candidates.where((room) => freeIn(room).isNotEmpty).toList()
                  : <RoomModel>[];
              final freeCount =
                  spaces.fold<int>(0, (sum, room) => sum + freeIn(room).length);
              final spaceGroups = <String, List<RoomModel>>{};
              for (final room in spaces) {
                spaceGroups.putIfAbsent(building(room), () => []).add(room);
              }
              final buildingsById = {
                for (final b in state.buildings) b.buildingId: b
              };
              final labels = <_RoomFilter, String>{
                _RoomFilter.all: 'All',
                _RoomFilter.available: 'Available',
                _RoomFilter.unavailable: 'Unavailable',
                _RoomFilter.full: 'Full',
                _RoomFilter.noBeds: 'No beds',
                _RoomFilter.rooms: 'Rooms',
                _RoomFilter.subrooms: 'Subrooms'
              };
              final usable =
                  state.rooms.where((room) => room.isAvailable(state.rooms));
              final vacantBeds = usable.fold<int>(
                  0, (sum, room) => sum + ownBeds(room).where(free).length);
              final occupiedBeds = state.beds
                  .where((bed) => bed.status == BedStatus.occupied)
                  .length;
              final bookedBeds = state.beds
                  .where((bed) =>
                      bed.status != BedStatus.occupied &&
                      reservedBedIds.contains(bed.bedId))
                  .length;

              final header = Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _summary(vacantBeds, occupiedBeds, bookedBeds),
                    const SizedBox(height: 14),
                    TextField(
                        controller: _search,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                            isDense: true,
                            hintText: 'Search room, subroom or building',
                            prefixIcon:
                                const Icon(CupertinoIcons.search, size: 20),
                            suffixIcon: _search.text.isNotEmpty
                                ? IconButton(
                                    tooltip: 'Clear search',
                                    icon: const Icon(CupertinoIcons.xmark,
                                        size: 18),
                                    onPressed: () => setState(_search.clear))
                                : null,
                            filled: true,
                            fillColor: Colors.white,
                            contentPadding:
                                const EdgeInsets.symmetric(vertical: 14),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: _line)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(color: _line)))),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(children: [
                          for (final entry in labels.entries)
                            Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ChoiceChip(
                                    label: Text(
                                        '${entry.value} (${candidates.where((room) => matches(room, entry.key)).length})'),
                                    selected: _filter == entry.key,
                                    onSelected: (_) =>
                                        setState(() => _filter = entry.key),
                                    selectedColor: _ink,
                                    backgroundColor: Colors.white,
                                    showCheckmark: false,
                                    visualDensity: VisualDensity.compact,
                                    labelStyle: TextStyle(
                                        fontSize: 13,
                                        color: _filter == entry.key
                                            ? Colors.white
                                            : _ink),
                                    shape: const StadiumBorder(),
                                    side: const BorderSide(color: _line))),
                        ])),
                    if (availableMode) ...[
                      const SizedBox(height: 8),
                      Wrap(spacing: 0, runSpacing: 8, children: [
                        for (final (kind, label) in const [
                          (_BedKind.any, 'Any'),
                          (_BedKind.lower, 'Lower bed'),
                          (_BedKind.upper, 'Upper bed'),
                          (_BedKind.unit, 'Whole unit'),
                        ])
                          Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: FilterChip(
                                  label: Text(label),
                                  selected: _bedKind == kind,
                                  onSelected: (_) =>
                                      setState(() => _bedKind = kind),
                                  showCheckmark: true,
                                  visualDensity: VisualDensity.compact,
                                  backgroundColor: Colors.white,
                                  selectedColor: AppTheme.secondaryColor
                                      .withValues(alpha: .12),
                                  labelStyle: const TextStyle(
                                      fontSize: 13, color: _ink),
                                  shape: const StadiumBorder(),
                                  side: const BorderSide(color: _line))),
                      ]),
                    ],
                    const SizedBox(height: 10),
                    Text(
                        availableMode
                            ? '${spaces.length} ${spaces.length == 1 ? 'space' : 'spaces'} · $freeCount free to rent now'
                            : '${filtered.length} of ${candidates.length} spaces',
                        style: const TextStyle(color: _muted, fontSize: 12)),
                  ]);

              final empty = Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(children: [
                    const Icon(CupertinoIcons.search, size: 40, color: _muted),
                    const SizedBox(height: 16),
                    Text(
                        state.rooms.isEmpty
                            ? 'No rooms yet'
                            : 'No matching rooms',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w500)),
                    const SizedBox(height: 8),
                    Text(
                        state.rooms.isEmpty
                            ? 'Add a room to start managing your spaces.'
                            : 'Try another search or availability filter.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _muted, height: 1.6)),
                    TextButton(
                        onPressed: () {
                          if (state.rooms.isEmpty) {
                            _addRoom();
                          } else {
                            setState(() {
                              _search.clear();
                              _filter = _RoomFilter.all;
                            });
                          }
                        },
                        child: Text(state.rooms.isEmpty
                            ? 'Add room'
                            : 'Reset filters')),
                  ]));

              final emptyAvailable = Padding(
                  padding: const EdgeInsets.symmetric(vertical: 40),
                  child: Column(children: [
                    const Icon(CupertinoIcons.bed_double,
                        size: 40, color: _muted),
                    const SizedBox(height: 16),
                    Text(
                        query.isNotEmpty || _bedKind != _BedKind.any
                            ? 'Nothing free matches'
                            : 'Everything is rented',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w500)),
                    const SizedBox(height: 8),
                    Text(
                        query.isNotEmpty || _bedKind != _BedKind.any
                            ? 'Try another search or bed type.'
                            : 'No beds or units are free right now. Booked beds are listed under Bookings.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: _muted, height: 1.6)),
                    TextButton(
                        onPressed: () => setState(() {
                              if (query.isNotEmpty ||
                                  _bedKind != _BedKind.any) {
                                _search.clear();
                                _bedKind = _BedKind.any;
                              } else {
                                _filter = _RoomFilter.all;
                              }
                            }),
                        child: Text(query.isNotEmpty || _bedKind != _BedKind.any
                            ? 'Clear filters'
                            : 'Show all rooms')),
                  ]));

              return Column(children: [
                if (state.isLoading)
                  const LinearProgressIndicator(minHeight: 2),
                Expanded(
                    child: RefreshIndicator(
                        onRefresh: () => refreshWorkspace(context),
                        child: LayoutBuilder(builder: (context, box) {
                          final width = box.maxWidth.clamp(0.0, 1200.0) - 32;
                          final columns =
                              width >= 1000 ? 3 : (width >= 640 ? 2 : 1);
                          final cardWidth =
                              (width - (columns - 1) * 12) / columns;
                          return ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              padding: EdgeInsets.fromLTRB(
                                  16 + (box.maxWidth - 32 - width) / 2,
                                  8,
                                  16 + (box.maxWidth - 32 - width) / 2,
                                  96),
                              children: [
                                header,
                                if (availableMode && spaces.isEmpty)
                                  emptyAvailable,
                                if (availableMode)
                                  for (final group in spaceGroups.entries) ...[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          2, 24, 2, 10),
                                      child: Row(children: [
                                        const Icon(
                                            CupertinoIcons.building_2_fill,
                                            size: 16,
                                            color: _muted),
                                        const SizedBox(width: 8),
                                        Expanded(
                                            child: Text(group.key,
                                                style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
                                                    color: _ink))),
                                        const SizedBox(width: 8),
                                        Flexible(
                                            child: Text(
                                                '${group.value.fold<int>(0, (sum, room) => sum + freeIn(room).length)} free',
                                                textAlign: TextAlign.end,
                                                style: const TextStyle(
                                                    color: _muted,
                                                    fontSize: 12))),
                                      ]),
                                    ),
                                    Wrap(
                                        spacing: 12,
                                        runSpacing: 12,
                                        children: [
                                          for (final room in group.value)
                                            SizedBox(
                                                width: cardWidth,
                                                child: AvailableSpaceCard(
                                                    room: room,
                                                    rooms: state.rooms,
                                                    freeBeds: freeIn(room),
                                                    allBeds: ownBeds(room),
                                                    buildingName: group.key,
                                                    buildingAddress:
                                                        buildingsById[room
                                                                    .buildingId]
                                                                ?.address ??
                                                            '')),
                                        ]),
                                  ],
                                if (!availableMode && filtered.isEmpty) empty,
                                if (!availableMode)
                                  for (final group in groups.entries) ...[
                                    Padding(
                                      padding: const EdgeInsets.fromLTRB(
                                          2, 24, 2, 10),
                                      child: Row(children: [
                                        const Icon(
                                            CupertinoIcons.building_2_fill,
                                            size: 16,
                                            color: _muted),
                                        const SizedBox(width: 8),
                                        Expanded(
                                            child: Text(group.key,
                                                style: const TextStyle(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w700,
                                                    color: _ink))),
                                        const SizedBox(width: 8),
                                        Flexible(
                                            child: Text(
                                                '${group.value.length} ${group.value.length == 1 ? 'space' : 'spaces'} · ${group.value.fold<int>(0, (sum, room) => sum + (room.isAvailable(state.rooms) ? vacant(room) : 0))} vacant',
                                                textAlign: TextAlign.end,
                                                style: const TextStyle(
                                                    color: _muted,
                                                    fontSize: 12))),
                                      ]),
                                    ),
                                    Wrap(
                                        spacing: 12,
                                        runSpacing: 12,
                                        children: [
                                          for (final room in group.value)
                                            SizedBox(
                                                width: cardWidth,
                                                child: _roomCard(context, room,
                                                    state, beds, vacant,
                                                    children: filtered
                                                        .where((child) =>
                                                            room.roomId !=
                                                                null &&
                                                            child.parentRoomId ==
                                                                room.roomId &&
                                                            child.buildingId ==
                                                                room.buildingId)
                                                        .toList())),
                                        ]),
                                  ],
                              ]);
                        }))),
              ]);
            }))));
  }
}
