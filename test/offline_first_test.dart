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
  List<RoomModel> remoteRooms = [];
  final remoteTenants = <String, TenantModel>{};
  final remotePayments = <String, PaymentModel>{};
  final remoteBeds = <String, BedModel>{};

  @override
  Future<void> addBuilding(BuildingModel building) async {
    await gate.future;
    saved.add(building.buildingName);
  }

  @override
  Future<void> addTenant(TenantModel tenant) async {
    await gate.future;
    remoteTenants[tenant.tenantId!] = tenant;
  }

  @override
  Future<void> updateTenant(TenantModel tenant) => addTenant(tenant);

  @override
  Future<void> addPayment(PaymentModel payment) async {
    await gate.future;
    remotePayments[payment.paymentId!] = payment;
  }

  @override
  Future<void> updateBedStatus(String bedId, BedStatus status) async {
    await gate.future;
    final bed = remoteBeds[bedId]!;
    remoteBeds[bedId] = BedModel(
        bedId: bedId, roomId: bed.roomId, bedType: bed.bedType, status: status);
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
  Future<List<RoomModel>> getRooms() => _download(remoteRooms);
  @override
  Future<List<TenantModel>> getTenants() async {
    await gate.future;
    return remoteTenants.values.toList();
  }

  @override
  Future<List<PaymentModel>> getPayments() async {
    await gate.future;
    return remotePayments.values.toList();
  }

  @override
  Future<List<BedModel>> getBeds() async {
    await gate.future;
    return remoteBeds.values.toList();
  }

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

  test('checkout saves the customer and payments for a later stay', () async {
    final room = RoomModel.fromJson(
        {'room_id': 'room', 'building_id': 'building', 'room_number': '101'});
    final bed = BedModel(
        bedId: 'bed',
        roomId: 'room',
        bedType: BedType.lower,
        status: BedStatus.vacant);
    sheets.remoteRooms = [room];
    sheets.remoteBeds['bed'] = bed;
    await local.saveRooms([room]);
    await local.saveBeds([bed]);
    open();

    final firstStay = TenantModel(
        tenantId: 'first-stay',
        tenantName: 'Returning Customer',
        phone: '0501234567',
        buildingId: 'building',
        roomId: 'room',
        bedId: 'bed',
        rentAmount: 750,
        advanceAmount: 100,
        joiningDate: DateTime(2025, 1, 1),
        rentDueDay: 1,
        active: true);
    await repository.addTenant(firstStay);
    await repository.addPayment(PaymentModel(
        paymentId: 'first-rent',
        tenantId: 'first-stay',
        amount: 750,
        paymentMonth: '2025-01',
        paidDate: firstStay.joiningDate));
    final departure = DateTime(2025, 1, 31);
    await repository.checkoutTenant(tenant: firstStay, checkoutDate: departure);

    final saved = (await repository.getTenants()).single;
    expect(saved.tenantId, firstStay.tenantId);
    expect(saved.active, isFalse);
    expect(saved.checkoutDate, departure);
    expect(saved.tenantName, firstStay.tenantName);
    expect(saved.phone, firstStay.phone);
    expect((await repository.getBeds()).single.status, BedStatus.vacant);

    await repository.addTenant(TenantModel(
        customerId: saved.customerKey,
        tenantName: saved.tenantName,
        phone: saved.phone,
        buildingId: 'building',
        roomId: 'room',
        bedId: 'bed',
        rentAmount: 850,
        advanceAmount: 0,
        joiningDate: DateTime(2025, 3, 1),
        rentDueDay: 1,
        active: true));

    sheets.gate.complete();
    await repository.triggerSync();
    final stays = await repository.getTenants();
    expect(stays, hasLength(2));
    final returned = stays.singleWhere((tenant) => tenant.active);
    final previous = stays.singleWhere((tenant) => !tenant.active);
    expect(returned.tenantId, isNot(previous.tenantId));
    expect(returned.customerId, previous.customerId);
    expect(returned.tenantName, previous.tenantName);
    expect(returned.phone, previous.phone);
    expect(returned.checkoutDate, isNull);
    expect(previous.toJson(), saved.toJson());
    final payment = (await repository.getPayments()).single;
    expect(payment.tenantId, previous.tenantId);
    expect(payment.amount, 750);
    expect((await repository.getBeds()).single.status, BedStatus.occupied);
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
