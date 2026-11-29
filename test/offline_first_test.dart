import 'dart:async';
import 'dart:io';

import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/booking_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/payment_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/models/tenant_model.dart';
import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/repositories/sync_worker.dart';
import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:bed_space/data/services/local_database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// A Google Sheets stand-in whose network calls finish only when released,
/// so tests can observe what the app does while Google is slow or offline.
class SlowSheets extends GoogleSheetsService {
  SlowSheets() : super(accessToken: '', sheetId: '');
  final gate = Completer<void>();
  final saved = <String>[];
  var downloads = 0;
  List<BuildingModel> remoteBuildings = [];

  @override
  Future<void> addBuilding(BuildingModel building) async {
    await gate.future;
    saved.add(building.buildingName);
  }

  Future<List<T>> _download<T>(List<T> value) async {
    await gate.future;
    return value;
  }

  @override
  Future<List<BuildingModel>> getBuildings() {
    downloads++;
    return _download(remoteBuildings);
  }

  @override
  Future<List<RoomModel>> getRooms() => _download([]);
  @override
  Future<List<TenantModel>> getTenants() => _download([]);
  @override
  Future<List<PaymentModel>> getPayments() => _download([]);
  @override
  Future<List<BedModel>> getBeds() => _download([]);
  @override
  Future<List<ExpenseModel>> getExpenses() => _download([]);
  @override
  Future<List<BookingModel>> getBookings() => _download([]);
}

BuildingModel building(String id, String name) => BuildingModel(
    buildingId: id, buildingName: name, address: '', totalRooms: 0);

void main() {
  late Directory directory;
  late LocalDatabaseService local;
  late SlowSheets sheets;
  late ManagementRepository repository;
  var sequence = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SyncWorker.isOffline = () async => false;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bedspace_offline_');
    await databaseFactory.setDatabasesPath(directory.path);
    await LocalDatabaseService.selectWorkspace('offline_${sequence++}');
    local = LocalDatabaseService();
    sheets = SlowSheets();
  });
  tearDown(() async {
    if (!sheets.gate.isCompleted) sheets.gate.complete();
    await repository.backgroundPush;
    repository.dispose();
    await (await local.database).close();
    await directory.delete(recursive: true);
  });

  ManagementRepository open() => repository = ManagementRepository(
      sheetsService: sheets,
      localService: local,
      connectivityChanges: const Stream.empty(),
      syncInterval: const Duration(hours: 1));

  test('a change is saved and shown without waiting for Google', () async {
    open();
    await repository
        .addBuilding(building('b1', 'Palm Residence'))
        .timeout(const Duration(seconds: 2));
    // Visible locally at once, still queued for Google.
    expect((await local.getBuildings()).single.buildingName, 'Palm Residence');
    expect(await local.getMutationQueue(), hasLength(1));
    expect(sheets.saved, isEmpty);

    sheets.gate.complete();
    await repository.backgroundPush;
    expect(sheets.saved, ['Palm Residence']);
    expect(await local.getMutationQueue(), isEmpty);
  });

  test('saved data appears immediately while the download is still running',
      () async {
    await local.saveSnapshot([
      [building('b1', 'Saved earlier')],
      <RoomModel>[],
      <TenantModel>[],
      <PaymentModel>[],
      <BedModel>[],
      <ExpenseModel>[],
      <BookingModel>[],
    ], expectedRevision: local.revision);
    open();
    final first = await repository
        .getAllDataStream()
        .first
        .timeout(const Duration(seconds: 2));
    expect((first['buildings'] as List<BuildingModel>).single.buildingName,
        'Saved earlier');
    expect(first['downloaded'], isTrue);
    expect(sheets.gate.isCompleted, isFalse,
        reason: 'shown before Google answered');
  });

  test('a device with nothing saved reports it has not downloaded yet',
      () async {
    sheets.remoteBuildings = [building('b1', 'From Sheets')];
    open();
    final updates = <Map<String, dynamic>>[];
    final subscription = repository.getAllDataStream().listen(updates.add);
    addTearDown(subscription.cancel);
    // The local read runs real database work; wait for it, not for turns.
    for (var i = 0; i < 1000 && updates.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(updates.first['downloaded'], isFalse);
    expect(updates.first['buildings'], isEmpty);

    sheets.gate.complete();
    // Wait for the real download (database work), not a fixed number of turns.
    for (var i = 0; i < 1000 && updates.last['downloaded'] != true; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    final latest = updates.last;
    expect(latest['downloaded'], isTrue);
    expect((latest['buildings'] as List<BuildingModel>).single.buildingName,
        'From Sheets');
    expect(await local.lastDownloadAt(), isNotNull);
  });
}
