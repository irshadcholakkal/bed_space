import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/models/bed_model.dart';
import '../../data/models/room_model.dart';
import '../../data/services/status_message_service.dart';
import '../blocs/management/management_bloc.dart';
import '../blocs/room/room_bloc.dart';
import '../screens/tenants_management_screen.dart';
import '../theme/app_theme.dart';
import 'booking_dialog.dart';
import 'page_status.dart';
import 'room_sharing_actions.dart';

/// Room facts and every bed's status. Tapping a free bed opens the tenant form.
void showRoomDetailBottomSheet(
    BuildContext context, RoomWithStats roomWithStats) {
  final roomBloc = context.read<RoomBloc>();
  roomBloc.add(RoomDetailRequested(roomWithStats.room.roomId ?? ''));

  showModalBottomSheet<(_BedAction, BedDetail)>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => BlocProvider.value(
      value: roomBloc,
      child: BlocBuilder<RoomBloc, RoomState>(
        builder: (context, state) {
          final isLoading = state is RoomsLoaded && state.isDetailsLoading;
          final details =
              state is RoomsLoaded ? state.selectedRoomDetails : null;
          final roomAvailable = roomWithStats.room.isAvailable(state
              .roomsByBuilding.values
              .expand((rooms) => rooms)
              .map((item) => item.room));

          return Container(
            constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(context).height * .9),
            padding: const EdgeInsets.all(24),
            decoration: const BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
            ),
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: Text(
                      roomWithStats.room.displayName(state
                          .roomsByBuilding.values
                          .expand((rooms) => rooms)
                          .map((item) => item.room)),
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.textColor,
                      ),
                    )),
                  ],
                ),
                const SizedBox(height: 24),
                _detailRow(
                  'Total Capacity',
                  '${roomWithStats.room.totalCapacity} ${roomWithStats.room.rentalUnitLabel}s',
                ),
                _detailRow(
                  roomWithStats.room.isWholeUnit
                      ? 'Monthly unit rent'
                      : 'Lower Bed Rent',
                  'د.إ${roomWithStats.room.lowerBedRent.toStringAsFixed(0)}',
                ),
                if (!roomWithStats.room.isWholeUnit)
                  _detailRow(
                    'Upper Bed Rent',
                    'د.إ${roomWithStats.room.upperBedRent.toStringAsFixed(0)}',
                  ),
                const Divider(height: 32),
                Text(
                  roomWithStats.room.isWholeUnit
                      ? 'Unit Availability'
                      : 'Bed Availability',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: AppTheme.primaryColor,
                  ),
                ),
                const SizedBox(height: 16),
                if (details == null && !isLoading)
                  const Center(
                    child: Text(
                      'Failed to load bed details',
                      style: TextStyle(color: AppTheme.errorColor),
                    ),
                  )
                else if (details != null)
                  ...details.map(
                    (bedDetail) => InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: roomAvailable &&
                                bedDetail.bed.status == BedStatus.vacant &&
                                bedDetail.booking == null &&
                                bedDetail.tenantName == null &&
                                bedDetail.bed.bedId?.isNotEmpty == true
                            ? () => Navigator.pop(
                                context, (_BedAction.tenant, bedDetail))
                            : null,
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: bedDetail.bed.status == BedStatus.vacant
                                ? AppTheme.secondaryColor
                                    .withValues(alpha: 0.05)
                                : AppTheme.primaryColor.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: (bedDetail.bed.status == BedStatus.vacant
                                      ? AppTheme.secondaryColor
                                      : AppTheme.primaryColor)
                                  .withValues(alpha: 0.1),
                            ),
                          ),
                          child: Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color:
                                      (bedDetail.bed.status == BedStatus.vacant
                                              ? AppTheme.secondaryColor
                                              : AppTheme.primaryColor)
                                          .withValues(alpha: 0.1),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  bedDetail.bed.bedType == BedType.lower
                                      ? CupertinoIcons.arrow_down
                                      : CupertinoIcons.arrow_up,
                                  size: 16,
                                  color:
                                      bedDetail.bed.status == BedStatus.vacant
                                          ? AppTheme.secondaryColor
                                          : AppTheme.primaryColor,
                                ),
                              ),
                              const SizedBox(width: 16),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      roomWithStats.room.isWholeUnit
                                          ? roomWithStats.room.roomType.label
                                          : '${bedDetail.bed.bedType == BedType.lower ? "Lower" : "Upper"} Bed',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14,
                                      ),
                                    ),
                                    if (roomAvailable &&
                                        bedDetail.bed.status ==
                                            BedStatus.vacant &&
                                        bedDetail.booking == null &&
                                        bedDetail.tenantName == null &&
                                        bedDetail.bed.bedId?.isNotEmpty == true)
                                      const Text('Tap to add tenant',
                                          style: TextStyle(
                                              fontSize: 12,
                                              color: AppTheme.secondaryColor)),
                                    if (bedDetail.booking != null)
                                      Text(
                                          'Booked by ${bedDetail.booking!.tenantName} from ${DateFormat('dd MMM yyyy').format(bedDetail.booking!.moveInDate)}',
                                          style: const TextStyle(fontSize: 12)),
                                    Text(
                                      bedDetail.bed.status == BedStatus.vacant
                                          ? bedDetail.booking == null
                                              ? 'Available'
                                              : 'Reserved'
                                          : 'Occupied by ${bedDetail.tenantName ?? "Unknown"}',
                                      style: TextStyle(
                                        color: bedDetail.bed.status ==
                                                BedStatus.vacant
                                            ? AppTheme.secondaryColor
                                            : AppTheme.secondaryTextColor,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (roomAvailable &&
                                  bedDetail.bed.status == BedStatus.vacant &&
                                  bedDetail.booking == null &&
                                  bedDetail.tenantName == null &&
                                  bedDetail.bed.bedId?.isNotEmpty == true) ...[
                                IconButton(
                                    tooltip: 'Book this bed',
                                    constraints: const BoxConstraints(
                                        minWidth: 48, minHeight: 48),
                                    icon: const Icon(
                                        Icons.event_available_outlined,
                                        size: 20),
                                    onPressed: () => Navigator.pop(
                                        context, (_BedAction.book, bedDetail))),
                                IconButton(
                                    tooltip: 'Share vacancy',
                                    constraints: const BoxConstraints(
                                        minWidth: 48, minHeight: 48),
                                    icon: const Icon(
                                        CupertinoIcons.square_arrow_up,
                                        size: 20),
                                    onPressed: () => Navigator.pop(context,
                                        (_BedAction.share, bedDetail))),
                              ],
                            ],
                          ),
                        )),
                  )
                else
                  Shimmer(
                      child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Wrap(spacing: 12, runSpacing: 12, children: [
                      for (var i = 0; i < 6; i++)
                        const SkeletonBox(width: 72, height: 72, radius: 12),
                    ]),
                  )),
                const SizedBox(height: 16),
                ElevatedButton(
                  onPressed: () => Navigator.pop(context),
                  style: ElevatedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: const Text('Close'),
                ),
                const SizedBox(height: 16),
              ],
            )),
          );
        },
      ),
    ),
  ).then((selection) {
    if (selection == null || !context.mounted) return;
    final (action, detail) = selection;
    final room = roomWithStats.room;
    final rent = detail.bed.bedType == BedType.lower
        ? room.lowerBedRent
        : room.upperBedRent;
    switch (action) {
      case _BedAction.tenant:
        TenantsManagementScreen.showAddTenantDialog(context,
            preSelectedBuildingId: room.buildingId,
            preSelectedRoomId: room.roomId,
            preSelectedBedId: detail.bed.bedId,
            preSelectedRentAmount: rent);
      case _BedAction.book:
        showBookingDialog(context, bedId: detail.bed.bedId);
      case _BedAction.share:
        final data = context.read<ManagementBloc>().state;
        final rooms = data is ManagementLoaded ? data.rooms : [room];
        final building = data is ManagementLoaded
            ? data.buildings
                .where((b) => b.buildingId == room.buildingId)
                .firstOrNull
            : null;
        showRoomShareDraft(context,
            media: room.media,
            message: StatusMessageService.vacancy(
                building: building?.buildingName ?? room.buildingId,
                address: building?.address ?? '',
                room: room.displayName(rooms),
                bedType:
                    detail.bed.bedType == BedType.lower ? 'Lower' : 'Upper',
                rent: rent));
    }
  });
}

enum _BedAction { tenant, book, share }

Widget _detailRow(String label, String value) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: const TextStyle(color: AppTheme.secondaryTextColor),
        ),
        Text(
          value,
          style: const TextStyle(
            fontWeight: FontWeight.w600,
            color: AppTheme.textColor,
          ),
        ),
      ],
    ),
  );
}
