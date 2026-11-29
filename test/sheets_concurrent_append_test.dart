import 'dart:convert';

import 'package:bed_space/data/models/bed_model.dart';
import 'package:bed_space/data/models/building_model.dart';
import 'package:bed_space/data/models/expense_model.dart';
import 'package:bed_space/data/models/room_model.dart';
import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// New records must use the Sheets append API, which picks the row on the
/// server, so two devices adding at once can't overwrite each other's row.
void main() {
  final cases = <String, Future<void> Function(GoogleSheetsService, String)>{
    'Buildings': (s, id) => s.addBuilding(BuildingModel(
        buildingId: id, buildingName: 'B', address: '', totalRooms: 0)),
    'Rooms': (s, id) => s.addRoom(RoomModel(
        roomId: id,
        buildingId: 'building',
        roomNumber: '101',
        totalCapacity: 2,
        lowerBedsCount: 1,
        upperBedsCount: 1,
        lowerBedRent: 0,
        upperBedRent: 0,
        utilityCostMonthly: 0)),
    'Beds': (s, id) => s.addBed(BedModel(
        bedId: id,
        roomId: 'room',
        bedType: BedType.lower,
        status: BedStatus.vacant)),
    'Expenses': (s, id) => s.addExpense(ExpenseModel(
        id: id,
        roomId: 'room',
        expenseType: ExpenseType.other,
        amount: 1,
        date: DateTime(2026))),
  };

  for (final entry in cases.entries) {
    final tab = entry.key;
    Future<List<http.Request>> run(String id) async {
      final writes = <http.Request>[];
      final client = MockClient((request) async {
        if (request.method == 'GET' && request.url.path.endsWith('sheet')) {
          return http.Response(
              jsonEncode({
                'sheets': [
                  {
                    'properties': {
                      'title': 'Rooms',
                      'sheetId': 1,
                      'gridProperties': {'columnCount': 14}
                    }
                  }
                ]
              }),
              200);
        }
        if (request.method == 'GET') {
          return http.Response(
              jsonEncode({
                'values': [
                  ['id'],
                  ['existing'],
                ]
              }),
              200);
        }
        final path = Uri.decodeComponent(request.url.path);
        if (path.contains('$tab!A')) writes.add(request);
        return http.Response('{}', 200);
      });
      await http.runWithClient(() async {
        await entry.value(
            GoogleSheetsService(
                accessToken: 't',
                sheetId: 'sheet',
                tokenProvider: () async => 't'),
            id);
      }, () => client);
      return writes;
    }

    test('a new $tab record is appended instead of written to a counted row',
        () async {
      final writes = await run('new');
      expect(writes, hasLength(1));
      expect(writes.single.method, 'POST');
      expect(Uri.decodeComponent(writes.single.url.path), endsWith(':append'));
    });

    test('an existing $tab record is updated in its own row', () async {
      final writes = await run('existing');
      expect(writes, hasLength(1));
      expect(writes.single.method, 'PUT');
      expect(Uri.decodeComponent(writes.single.url.path), contains('A2:'));
    });
  }
}
