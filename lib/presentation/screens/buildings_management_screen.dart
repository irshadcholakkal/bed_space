import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../blocs/management/management_bloc.dart';
import '../../data/models/bed_model.dart';
import '../../data/models/building_model.dart';
import '../theme/app_theme.dart';
import '../widgets/add_building_form.dart';
import '../widgets/page_status.dart';
import '../widgets/refresh_workspace.dart';

const _line = Color(0xFFEDEDED);

/// One building's size and occupancy.
class _Stats {
  final int rooms, beds, occupied;
  const _Stats(this.rooms, this.beds, this.occupied);
}

_Stats _statsFor(ManagementLoaded state, String? buildingId) {
  final roomIds = {
    for (final room in state.rooms)
      if (room.buildingId == buildingId && !room.isFlat) room.roomId
  };
  final beds = state.beds.where((bed) => roomIds.contains(bed.roomId)).toList();
  final taken = {
    for (final tenant in state.tenants)
      if (tenant.active) tenant.bedId
  };
  return _Stats(
    state.rooms.where((room) => room.buildingId == buildingId).length,
    beds.length,
    beds
        .where((bed) =>
            bed.status == BedStatus.occupied || taken.contains(bed.bedId))
        .length,
  );
}

String _count(int n, String one) => '$n $one${n == 1 ? '' : 's'}';

/// Buildings: a quiet list with occupancy; tap opens the building's rooms.
class BuildingsManagementScreen extends StatelessWidget {
  const BuildingsManagementScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.backgroundColor,
      appBar: AppBar(
        title: const Text('Buildings'),
        backgroundColor: AppTheme.backgroundColor,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton.icon(
              onPressed: () => showAddBuildingDialog(context),
              icon: const Icon(CupertinoIcons.add, size: 18),
              label: const Text('Add'),
            ),
          ),
        ],
      ),
      body: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          if (state is! ManagementLoaded) return const SizedBox.shrink();
          if (state.isLoading && state.buildings.isEmpty) {
            return const SkeletonList(header: false);
          }
          if (state.error != null && state.buildings.isEmpty) {
            return PageError(
              error: state.error,
              onRetry: () =>
                  context.read<ManagementBloc>().add(const LoadBuildings()),
            );
          }
          if (state.buildings.isEmpty) return const _Empty();

          final stats = {
            for (final building in state.buildings)
              building.buildingId: _statsFor(state, building.buildingId)
          };
          final beds = stats.values.fold<int>(0, (sum, s) => sum + s.beds);
          final occupied =
              stats.values.fold<int>(0, (sum, s) => sum + s.occupied);

          return RefreshIndicator(
            color: AppTheme.primaryColor,
            onRefresh: () => refreshWorkspace(context),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
                  child: Text(
                    '${_count(state.buildings.length, 'building')} · '
                    '$occupied of ${_count(beds, 'bed')} occupied',
                    key: const ValueKey('buildings-summary'),
                    style: const TextStyle(
                        color: AppTheme.secondaryTextColor, fontSize: 13),
                  ),
                ),
                Material(
                  color: Colors.white,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: const BorderSide(color: _line),
                  ),
                  child: Column(children: [
                    for (var i = 0; i < state.buildings.length; i++) ...[
                      if (i > 0)
                        const Divider(height: 1, indent: 16, color: _line),
                      _BuildingRow(
                        building: state.buildings[i],
                        stats: stats[state.buildings[i].buildingId]!,
                        onEdit: () => _showEditBuildingDialog(
                            context, state.buildings[i]),
                      ),
                    ],
                  ]),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  static void showAddBuildingDialog(BuildContext context) =>
      showAddBuildingForm(context);

  void _showEditBuildingDialog(BuildContext context, BuildingModel building) =>
      showEditBuildingForm(context, building,
          onDelete: () => _confirmDelete(context, building));

  /// A building with rooms cannot be deleted: its rooms and tenants would be
  /// left without a building.
  void _confirmDelete(BuildContext context, BuildingModel building) {
    final bloc = context.read<ManagementBloc>();
    final state = bloc.state;
    final rooms = state is ManagementLoaded
        ? state.rooms.where((r) => r.buildingId == building.buildingId).length
        : 0;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(rooms > 0
            ? "Can't delete ${building.buildingName}"
            : 'Delete ${building.buildingName}?'),
        content: Text(rooms > 0
            ? 'It still has ${_count(rooms, 'room')}. Delete or move them on '
                'the Rooms page first.'
            : 'This removes the building. It cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(rooms > 0 ? 'OK' : 'Cancel')),
          if (rooms == 0)
            FilledButton(
              style:
                  FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
              onPressed: () {
                if (building.buildingId != null) {
                  bloc.add(DeleteBuilding(building.buildingId!));
                }
                Navigator.pop(dialog);
              },
              child: const Text('Delete'),
            ),
        ],
      ),
    );
  }
}

class _BuildingRow extends StatelessWidget {
  final BuildingModel building;
  final _Stats stats;
  final VoidCallback onEdit;
  const _BuildingRow(
      {required this.building, required this.stats, required this.onEdit});

  @override
  Widget build(BuildContext context) {
    final share = stats.beds == 0 ? 0.0 : stats.occupied / stats.beds;
    final free = stats.beds - stats.occupied;
    return InkWell(
      onTap: () => context.push(Uri(path: '/rooms', queryParameters: {
        'building': building.buildingId ?? '',
      }).toString()),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
        child: Row(children: [
          Expanded(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(building.buildingName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                      color: AppTheme.textColor)),
              if (building.address.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(building.address,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.secondaryTextColor, fontSize: 13)),
              ],
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: share,
                  minHeight: 4,
                  backgroundColor: _line,
                  valueColor:
                      const AlwaysStoppedAnimation(AppTheme.primaryColor),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                stats.rooms == 0
                    ? 'No rooms yet'
                    : '${_count(stats.rooms, 'room')} · '
                        '${stats.occupied}/${stats.beds} occupied'
                        '${free > 0 ? ' · $free free' : ''}',
                style: const TextStyle(
                    color: AppTheme.secondaryTextColor, fontSize: 12),
              ),
            ]),
          ),
          IconButton(
            tooltip: 'Edit ${building.buildingName}',
            onPressed: onEdit,
            icon: const Icon(CupertinoIcons.ellipsis,
                size: 20, color: AppTheme.secondaryTextColor),
          ),
        ]),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(CupertinoIcons.building_2_fill,
                size: 40, color: AppTheme.softGrey),
            const SizedBox(height: 12),
            const Text('No buildings yet',
                style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textColor)),
            const SizedBox(height: 4),
            const Text('Add a building, then its flats and rooms.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.secondaryTextColor)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () =>
                  BuildingsManagementScreen.showAddBuildingDialog(context),
              icon: const Icon(CupertinoIcons.add, size: 18),
              label: const Text('Add building'),
            ),
          ]),
        ),
      );
}
