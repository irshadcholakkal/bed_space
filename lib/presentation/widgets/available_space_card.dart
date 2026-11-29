import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/room_model.dart';
import '../../data/services/status_message_service.dart';
import '../screens/tenants_management_screen.dart';
import '../theme/app_theme.dart';
import 'booking_dialog.dart';
import 'room_sharing_actions.dart';

/// One rentable space with its free beds listed, each with a price and the
/// three things people do with a free bed: move a tenant in, book it for a
/// later date, or share the vacancy.
class AvailableSpaceCard extends StatefulWidget {
  final RoomModel room;
  final List<RoomModel> rooms;

  /// Free beds to show, already filtered by bed type.
  final List<BedModel> freeBeds;

  /// Every bed in this space, so beds keep stable numbers ("Upper bed 2").
  final List<BedModel> allBeds;
  final String buildingName;
  final String buildingAddress;

  const AvailableSpaceCard({
    super.key,
    required this.room,
    required this.rooms,
    required this.freeBeds,
    required this.allBeds,
    required this.buildingName,
    required this.buildingAddress,
  });

  @override
  State<AvailableSpaceCard> createState() => _AvailableSpaceCardState();
}

class _AvailableSpaceCardState extends State<AvailableSpaceCard> {
  static const _ink = AppTheme.textColor;
  static const _muted = AppTheme.secondaryTextColor;
  static const _line = Color(0xFFEBEBEB);
  static const _collapsedCount = 3;
  bool _showAll = false;

  static String money(double value) =>
      'AED ${NumberFormat('#,##0').format(value)}';

  double _rent(BedModel bed) => bed.bedType == BedType.lower
      ? widget.room.lowerBedRent
      : widget.room.upperBedRent;

  String _bedName(BedModel bed) {
    final room = widget.room;
    if (room.isWholeUnit) return 'Whole ${room.roomType.label.toLowerCase()}';
    final number = widget.allBeds
            .where((other) => other.bedType == bed.bedType)
            .toList()
            .indexOf(bed) +
        1;
    return '${bed.bedType == BedType.lower ? 'Lower' : 'Upper'} bed $number';
  }

  /// "Lower AED 650 · Upper AED 600" or "AED 900" for a whole unit.
  String get _priceLine {
    final room = widget.room;
    if (room.isWholeUnit) return '${money(room.lowerBedRent)} / month';
    final kinds = widget.freeBeds.map((bed) => bed.bedType).toSet();
    return [
      if (kinds.contains(BedType.lower)) 'Lower ${money(room.lowerBedRent)}',
      if (kinds.contains(BedType.upper)) 'Upper ${money(room.upperBedRent)}',
    ].join('  ·  ');
  }

  void _addTenant(BedModel bed) =>
      TenantsManagementScreen.showAddTenantDialog(context,
          preSelectedBuildingId: widget.room.buildingId,
          preSelectedRoomId: widget.room.roomId,
          preSelectedBedId: bed.bedId,
          preSelectedRentAmount: _rent(bed));

  void _share(BedModel bed) => showRoomShareDraft(context,
      media: widget.room.media,
      message: StatusMessageService.vacancy(
          building: widget.buildingName,
          address: widget.buildingAddress,
          room: widget.room.displayName(widget.rooms),
          bedType: widget.room.isWholeUnit
              ? widget.room.roomType.label
              : bed.bedType == BedType.lower
                  ? 'Lower'
                  : 'Upper',
          rent: _rent(bed)));

  Widget _bedRow(BedModel bed) {
    final usable = bed.bedId?.isNotEmpty == true;
    return Container(
      key: ValueKey('free-bed-${bed.bedId}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration:
          const BoxDecoration(border: Border(top: BorderSide(color: _line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Icon(
              widget.room.isWholeUnit
                  ? CupertinoIcons.house
                  : bed.bedType == BedType.lower
                      ? CupertinoIcons.arrow_down_to_line
                      : CupertinoIcons.arrow_up_to_line,
              size: 16,
              color: AppTheme.secondaryColor),
          const SizedBox(width: 8),
          Expanded(
              child: Text(_bedName(bed),
                  style: const TextStyle(
                      fontWeight: FontWeight.w600, color: _ink))),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Text(money(_rent(bed)),
                style:
                    const TextStyle(fontWeight: FontWeight.w600, color: _ink)),
          ),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
              child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      backgroundColor: AppTheme.primaryColor),
                  icon: const Icon(Icons.person_add_alt_1, size: 18),
                  label: const Text('Add tenant',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: usable ? () => _addTenant(bed) : null)),
          const SizedBox(width: 8),
          Expanded(
              child: OutlinedButton.icon(
                  style:
                      OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                  icon: const Icon(Icons.event_available_outlined, size: 18),
                  label: const Text('Book',
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  onPressed: usable
                      ? () => showBookingDialog(context, bedId: bed.bedId)
                      : null)),
          IconButton(
              tooltip: 'Share vacancy',
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              icon: const Icon(CupertinoIcons.square_arrow_up, size: 20),
              onPressed: () => _share(bed)),
        ]),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final room = widget.room;
    final beds = widget.freeBeds;
    final shown = _showAll ? beds : beds.take(_collapsedCount).toList();
    final hidden = beds.length - shown.length;
    final unit = room.isWholeUnit ? 'unit' : 'bed';
    return Material(
      key: ValueKey('available-room-${room.roomId}'),
      color: Colors.white,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: _line)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                  child: Text(room.displayName(widget.rooms),
                      style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: _ink))),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                      color: AppTheme.secondaryColor.withValues(alpha: .1),
                      borderRadius: BorderRadius.circular(999)),
                  child: Text(
                      '${beds.length} ${beds.length == 1 ? unit : '${unit}s'} free',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppTheme.secondaryColor,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ]),
            const SizedBox(height: 4),
            Text('${room.roomType.label}  ·  $_priceLine',
                style: const TextStyle(color: _muted, fontSize: 13)),
          ]),
        ),
        for (final bed in shown) _bedRow(bed),
        if (hidden > 0 || (_showAll && beds.length > _collapsedCount))
          TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: _ink,
                  shape: const RoundedRectangleBorder(),
                  textStyle: const TextStyle(
                      fontWeight: FontWeight.w600,
                      decoration: TextDecoration.none)),
              onPressed: () => setState(() => _showAll = !_showAll),
              child: Text(_showAll
                  ? 'Show fewer'
                  : 'Show $hidden more free ${hidden == 1 ? unit : '${unit}s'}')),
      ]),
    );
  }
}
