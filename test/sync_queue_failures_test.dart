import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/repositories/sync_worker.dart';
import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:bed_space/data/services/local_database_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Fails buildings whose id is in [rejected] with [error]; records the rest.
class ScriptedSheets extends GoogleSheetsService {
  ScriptedSheets() : super(accessToken: '', sheetId: '');
  final synced = <String>[];
  final rejected = <String>{};
  Object error = StateError('Rejected');

  @override
  Future<void> addBuilding(BuildingModel building) async {
    if (rejected.contains(building.buildingId)) throw error;
    synced.add(building.buildingId!);
  }
}

void main() {
  late Directory directory;
  late LocalDatabaseService local;
  late ScriptedSheets sheets;
  var sequence = 0;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
    SyncWorker.isOffline = () async => false;
  });
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('bedspace_queue_');
    await databaseFactory.setDatabasesPath(directory.path);
    await LocalDatabaseService.selectWorkspace('queue_test_${sequence++}');
    local = LocalDatabaseService();
    sheets = ScriptedSheets();
  });
  tearDown(() async {
    await (await local.database).close();
    await directory.delete(recursive: true);
  });

  Future<void> queue(String id) => local.addToQueue({
        'id': 'mutation_$id',
        'type': 'ADD_BUILDING',
        'payload': jsonEncode(BuildingModel(
                buildingId: id, buildingName: id, address: '', totalRooms: 0)
            .toJson()),
        'timestamp': DateTime.now().toIso8601String(),
        'retry_count': 0,
      });
  Future<bool> sync() =>
      SyncWorker().processQueue(sheetsService: sheets, localService: local);

  test('a change Sheets keeps rejecting is set aside after the attempt limit',
      () async {
    sheets.rejected.add('bad');
    await queue('bad');
    await queue('good');

    for (var i = 1; i < SyncWorker.maxMutationAttempts; i++) {
      expect(await sync(), isFalse);
      expect(sheets.synced, isEmpty, reason: 'order is kept while retrying');
      expect((await local.getMutationQueue()).first['retry_count'], i);
    }
    expect(await sync(), isFalse, reason: 'a parked change is reported');

    expect(sheets.synced, ['good']);
    expect(await local.getMutationQueue(), isEmpty);
    final failed = await local.getFailedMutations();
    expect(failed.single['id'], 'mutation_bad');
    expect(failed.single['retry_count'], SyncWorker.maxMutationAttempts);
    expect(failed.single['error'], contains('Rejected'));
    expect(
        jsonDecode(failed.single['payload'] as String)['building_id'], 'bad');
  });

  test('connection problems pause the queue without using up attempts',
      () async {
    for (final error in [
      GoogleConnectionError('Google connection needs renewal.'),
      TimeoutException('slow'),
      SheetsApiException(429, 'quota'),
      SheetsApiException(503, 'unavailable'),
    ]) {
      sheets
        ..rejected.add('waiting')
        ..error = error;
      await queue('waiting');
      for (var i = 0; i < SyncWorker.maxMutationAttempts + 2; i++) {
        expect(await sync(), isFalse);
      }
      final pending = await local.getMutationQueue();
      expect(pending.single['retry_count'], 0, reason: '$error');
      expect(await local.getFailedMutations(), isEmpty);

      sheets.rejected.clear();
      expect(await sync(), isTrue);
      expect(sheets.synced.last, 'waiting');
    }
  });

  test('only request-specific Sheets errors count against a change', () {
    expect(
        SyncWorker.isTransientSyncError(SheetsApiException(400, '')), isFalse);
    expect(
        SyncWorker.isTransientSyncError(SheetsApiException(401, '')), isTrue);
    expect(SyncWorker.isTransientSyncError(const FormatException()), isFalse);
    expect(SyncWorker.isTransientSyncError(UnsupportedError('type')), isFalse);
  });
}
