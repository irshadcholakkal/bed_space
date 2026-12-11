import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/building_model.dart';
import '../../data/models/room_model.dart';
import '../../data/models/tenant_model.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'add_tenant_form.dart' show bedLabel, bedRent;
import 'form_sheet.dart';

const _line = Color(0xFFE6E6E6);
const _muted = AppTheme.secondaryTextColor;

/// Moves a tenant to another vacant bed. Their rent, advance and payment
/// records stay as they are.
Future<void> showTenantTransfer(
    BuildContext context, TenantModel tenant) async {
  final bloc = context.read<ManagementBloc>();
  final selected = await showFormSheet<String>(
      context,
      (_) => BlocProvider.value(
          value: bloc, child: TenantTransferSheet(tenant: tenant)));
  if (selected == null || !context.mounted) return;
  final state = bloc.state;
  if (state is! ManagementLoaded) return;
  final bed = state.beds.where((b) => b.bedId == selected).firstOrNull;
  final room = state.rooms.where((r) => r.roomId == bed?.roomId).firstOrNull;
  if (bed == null ||
      room == null ||
      bed.status != BedStatus.vacant ||
      !room.isAvailable(state.rooms)) {
    return;
  }
  bloc.add(UpdateTenant(tenant.copyWith(
      buildingId: room.buildingId, roomId: room.roomId, bedId: bed.bedId)));
}

/// Beds the tenant can move to: vacant, not booked, in an available room,
/// and not their own bed.
List<BedModel> transferCandidates(ManagementLoaded state, TenantModel tenant) =>
    state.beds
        .where((b) =>
            b.status == BedStatus.vacant &&
            b.bedId != null &&
            b.bedId != tenant.bedId &&
            !state.reservedBedIds.contains(b.bedId) &&
            state.rooms.any(
                (r) => r.roomId == b.roomId && r.isAvailable(state.rooms)) &&
            !state.tenants.any((t) => t.active && t.bedId == b.bedId))
        .toList();

/// The transfer sheet: where the tenant is now, where they go, and every
/// free bed grouped by building and room. Pops with the chosen bed id.
class TenantTransferSheet extends StatefulWidget {
  final TenantModel tenant;
  const TenantTransferSheet({super.key, required this.tenant});

  @override
  State<TenantTransferSheet> createState() => _TenantTransferSheetState();
}

class _TenantTransferSheetState extends State<TenantTransferSheet> {
  final _search = TextEditingController();
  String? _selected;

  /// Null shows every building.
  String? _building;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      BlocBuilder<ManagementBloc, ManagementState>(builder: (context, state) {
        if (state is! ManagementLoaded) {
          return const FormSheet(
              title: 'Transfer tenant',
              actionLabel: 'Transfer',
              onAction: null,
              children: [
                Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                )
              ]);
        }
        return _content(state);
      });

  Widget _content(ManagementLoaded state) {
    final tenant = widget.tenant;
    RoomModel? roomOf(String? id) =>
        state.rooms.where((r) => r.roomId == id).firstOrNull;
    BuildingModel? buildingOf(String? id) =>
        state.buildings.where((b) => b.buildingId == id).firstOrNull;
    List<BedModel> bedsOf(String? roomId) =>
        state.beds.where((b) => b.roomId == roomId).toList();
    String place(RoomModel room, BedModel? bed) => [
          buildingOf(room.buildingId)?.buildingName ??
              'Building ${room.buildingId}',
          room.displayName(state.rooms),
          if (bed != null && !room.isWholeUnit)
            bedLabel(room, bed, bedsOf(room.roomId)),
        ].join(' · ');

    final currentRoom = roomOf(tenant.roomId);
    final currentBed =
        state.beds.where((b) => b.bedId == tenant.bedId).firstOrNull;
    final candidates = transferCandidates(state, tenant);
    final chosen = candidates.where((b) => b.bedId == _selected).firstOrNull;
    final chosenRoom = roomOf(chosen?.roomId);

    // Buildings with a free bed; the tenant's own building first.
    final buildingIds = <String>{
      for (final bed in candidates) roomOf(bed.roomId)!.buildingId
    }.toList()
      ..sort((a, b) => a == tenant.buildingId
          ? -1
          : b == tenant.buildingId
              ? 1
              : (buildingOf(a)?.buildingName ?? a)
                  .compareTo(buildingOf(b)?.buildingName ?? b));

    final query = _search.text.trim().toLowerCase();
    final shown = candidates.where((bed) {
      final room = roomOf(bed.roomId)!;
      if (_building != null && room.buildingId != _building) return false;
      return query.isEmpty || place(room, bed).toLowerCase().contains(query);
    }).toList();

    // building -> room -> free beds, the tenant's current room first.
    final groups = <String, Map<RoomModel, List<BedModel>>>{};
    for (final id in buildingIds) {
      final rooms = <RoomModel, List<BedModel>>{};
      for (final bed in shown) {
        final room = roomOf(bed.roomId)!;
        if (room.buildingId == id) rooms.putIfAbsent(room, () => []).add(bed);
      }
      if (rooms.isEmpty) continue;
      final sorted = rooms.keys.toList()
        ..sort((a, b) => a.roomId == tenant.roomId
            ? -1
            : b.roomId == tenant.roomId
                ? 1
                : a
                    .displayName(state.rooms)
                    .compareTo(b.displayName(state.rooms)));
      groups[id] = {for (final room in sorted) room: rooms[room]!};
    }

    final listedRent = chosen == null ? null : bedRent(chosenRoom!, chosen);
    final rentDiffers = listedRent != null &&
        listedRent > 0 &&
        (listedRent - tenant.rentAmount).abs() > .005;

    return FormSheet(
      title: 'Transfer ${tenant.tenantName}',
      subtitle: 'Pick a free bed. Rent, advance and payments stay the same.',
      actionLabel: chosen == null
          ? 'Choose a bed'
          : 'Move to ${chosenRoom!.displayName(state.rooms)}'
              '${chosenRoom.isWholeUnit ? '' : ' · ${bedLabel(chosenRoom, chosen, bedsOf(chosenRoom.roomId))}'}',
      onAction:
          chosen == null ? null : () => Navigator.pop(context, chosen.bedId),
      summary: rentDiffers
          ? 'Listed rent there is ${formatMoney(listedRent)}. '
              '${tenant.tenantName} keeps paying ${formatMoney(tenant.rentAmount)}.'
          : null,
      children: [
        const SizedBox(height: 12),
        _MoveCard(
          from: currentRoom == null
              ? 'Not assigned'
              : place(currentRoom, currentBed),
          to: chosen == null ? null : place(chosenRoom!, chosen),
          onClear:
              chosen == null ? null : () => setState(() => _selected = null),
        ),
        if (candidates.isEmpty)
          const _Empty(
              icon: CupertinoIcons.bed_double,
              title: 'No free beds',
              body: 'Every bed in an available room is taken or booked. '
                  'Free one up or add a room first.')
        else ...[
          if (candidates.length > 6) ...[
            const SizedBox(height: 16),
            TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                hintText: 'Search building, room or bed',
                prefixIcon: const Icon(CupertinoIcons.search, size: 18),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear search',
                        icon: const Icon(CupertinoIcons.clear_circled_solid,
                            size: 18),
                        onPressed: () => setState(_search.clear)),
              ),
            ),
          ],
          if (buildingIds.length > 1) ...[
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final id in [null, ...buildingIds]) ...[
                  ChoiceChip(
                    label: Text(id == null
                        ? 'All buildings'
                        : buildingOf(id)?.buildingName ?? 'Building $id'),
                    selected: _building == id,
                    onSelected: (_) => setState(() => _building = id),
                  ),
                  const SizedBox(width: 6),
                ],
              ]),
            ),
          ],
          if (groups.isEmpty)
            _Empty(
                icon: CupertinoIcons.search,
                title: 'No matching beds',
                body: 'Try another search or building.',
                action: TextButton(
                    onPressed: () => setState(() {
                          _search.clear();
                          _building = null;
                        }),
                    child: const Text('Show all free beds'))),
          for (final building in groups.entries) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 20, 2, 8),
              child: Row(children: [
                const Icon(CupertinoIcons.building_2_fill,
                    size: 14, color: _muted),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                      (buildingOf(building.key)?.buildingName ??
                              'Building ${building.key}')
                          .toUpperCase(),
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: .4,
                          color: _muted)),
                ),
                Text(
                    '${building.value.values.fold<int>(0, (n, beds) => n + beds.length)} free',
                    style: const TextStyle(fontSize: 12, color: _muted)),
              ]),
            ),
            for (final room in building.value.entries)
              _RoomCard(
                room: room.key,
                name: room.key.displayName(state.rooms),
                current: room.key.roomId == tenant.roomId,
                totalBeds: bedsOf(room.key.roomId).length,
                children: [
                  for (final bed in room.value)
                    _BedOption(
                      key: ValueKey('transfer-bed-${bed.bedId}'),
                      label: bedLabel(room.key, bed, bedsOf(room.key.roomId)),
                      bed: bed,
                      rent: bedRent(room.key, bed),
                      selected: bed.bedId == _selected,
                      onTap: () => setState(() => _selected = bed.bedId),
                    ),
                ],
              ),
          ],
        ],
      ],
    );
  }
}

/// From → To, so the move is clear before confirming.
class _MoveCard extends StatelessWidget {
  final String from;
  final String? to;
  final VoidCallback? onClear;
  const _MoveCard({required this.from, required this.to, this.onClear});

  @override
  Widget build(BuildContext context) {
    Widget row(IconData icon, Color color, String label, String text,
            {bool placeholder = false, Widget? trailing}) =>
        Row(children: [
          CircleAvatar(
              radius: 16,
              backgroundColor: color.withValues(alpha: .1),
              child: Icon(icon, size: 16, color: color)),
          const SizedBox(width: 12),
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(fontSize: 12, color: _muted)),
              Text(text,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: placeholder ? _muted : AppTheme.textColor)),
            ]),
          ),
          if (trailing != null) trailing,
        ]);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
      decoration: BoxDecoration(
        color: const Color(0xFFF7F7F7),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(children: [
        row(CupertinoIcons.location_solid, _muted, 'Now', from),
        const Padding(
          padding: EdgeInsets.only(left: 15),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SizedBox(
                height: 18,
                child: VerticalDivider(width: 2, thickness: 2, color: _line)),
          ),
        ),
        row(
            CupertinoIcons.arrow_down,
            to == null ? _muted : AppTheme.primaryColor,
            'Moving to',
            to ?? 'Pick a bed below',
            placeholder: to == null,
            trailing: onClear == null
                ? null
                : IconButton(
                    tooltip: 'Clear choice',
                    onPressed: onClear,
                    icon: const Icon(CupertinoIcons.xmark_circle_fill,
                        size: 18, color: _muted))),
      ]),
    );
  }
}

/// One room with its free beds.
class _RoomCard extends StatelessWidget {
  final RoomModel room;
  final String name;
  final bool current;
  final int totalBeds;
  final List<Widget> children;
  const _RoomCard(
      {required this.room,
      required this.name,
      required this.current,
      required this.totalBeds,
      required this.children});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(name,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                if (current)
                  const _Tag('Current room', AppTheme.secondaryColor),
                Text(
                    room.isWholeUnit
                        ? room.roomType.label
                        : '${children.length} of $totalBeds free',
                    style: const TextStyle(fontSize: 12, color: _muted)),
              ]),
          const SizedBox(height: 10),
          LayoutBuilder(builder: (context, constraints) {
            // Two beds per row on phones, more on wider sheets.
            final columns = constraints.maxWidth >= 420 ? 3 : 2;
            final width = (constraints.maxWidth - 8 * (columns - 1)) / columns;
            return Wrap(spacing: 8, runSpacing: 8, children: [
              for (final child in children)
                SizedBox(width: width, child: child),
            ]);
          }),
        ]),
      );
}

/// A selectable bed: kind, name and listed rent.
class _BedOption extends StatelessWidget {
  final String label;
  final BedModel bed;
  final double rent;
  final bool selected;
  final VoidCallback onTap;
  const _BedOption(
      {super.key,
      required this.label,
      required this.bed,
      required this.rent,
      required this.selected,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    const accent = AppTheme.primaryColor;
    return Semantics(
      selected: selected,
      button: true,
      child: Material(
        color: selected ? accent.withValues(alpha: .06) : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
              color: selected ? accent : _line, width: selected ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 8, 10),
            child: Row(children: [
              Icon(
                  bed.bedType == BedType.upper
                      ? CupertinoIcons.arrow_up_square
                      : CupertinoIcons.bed_double,
                  size: 20,
                  color: selected ? accent : _muted),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w600, fontSize: 13)),
                      if (rent > 0)
                        Text('${formatMoney(rent)}/mo',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontSize: 12, color: _muted)),
                    ]),
              ),
              Icon(
                  selected
                      ? CupertinoIcons.check_mark_circled_solid
                      : CupertinoIcons.circle,
                  size: 18,
                  color: selected ? accent : _line),
            ]),
          ),
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  const _Tag(this.text, this.color);

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .1),
            borderRadius: BorderRadius.circular(6)),
        child: Text(text,
            style: TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, color: color)),
      );
}

class _Empty extends StatelessWidget {
  final IconData icon;
  final String title, body;
  final Widget? action;
  const _Empty(
      {required this.icon,
      required this.title,
      required this.body,
      this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(children: [
          Icon(icon, size: 32, color: _muted),
          const SizedBox(height: 8),
          Text(title,
              style:
                  const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          const SizedBox(height: 4),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted)),
          if (action != null) action!,
        ]),
      );
}
