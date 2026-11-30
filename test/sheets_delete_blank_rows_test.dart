import 'dart:convert';

import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Sheets returns previously deleted (blanked) interior rows as empty lists.
/// Deletes must skip them instead of throwing a RangeError.
void main() {
  final cases = <String, Future<void> Function(GoogleSheetsService)>{
    'bed': (s) => s.deleteBed('target'),
    'expense': (s) => s.deleteExpense('target'),
    'building': (s) => s.deleteBuilding('target'),
    'tenant': (s) => s.deleteTenant('target'),
    'payment': (s) => s.deletePayment('target'),
  };

  for (final entry in cases.entries) {
    test('deleting a ${entry.key} skips blank rows left by earlier deletes',
        () async {
      final writes = <http.Request>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          if (entry.key == 'tenant' &&
              request.url.queryParameters.containsKey('fields')) {
            return http.Response(
                jsonEncode({
                  'sheets': [
                    {
                      'properties': {
                        'title': 'Tenants',
                        'gridProperties': {'columnCount': 16},
                      }
                    }
                  ]
                }),
                200);
          }
          if (request.url.path.endsWith('Tenants!M1:P1')) {
            return http.Response(
                jsonEncode({
                  'values': [
                    [
                      'monthly_discount',
                      'monthly_extras',
                      'customer_id',
                      'room_history'
                    ]
                  ]
                }),
                200);
          }
          return http.Response(
              jsonEncode({
                'values': [
                  [],
                  ['target', 'x', 'y', 'z'],
                ]
              }),
              200);
        }
        writes.add(request);
        return http.Response('{}', 200);
      });
      await http.runWithClient(() async {
        final sheets = GoogleSheetsService(
            accessToken: 'token',
            sheetId: 'sheet',
            tokenProvider: () async => 'token');
        await entry.value(sheets);
      }, () => client);
      expect(writes, hasLength(1));
      final write = writes.single;
      final range = Uri.decodeComponent(write.url.path);
      expect(range, contains('3'));
      if (entry.key == 'tenant') {
        expect(range, endsWith('Tenants!A3:P3'));
        expect(jsonDecode(write.body)['values'], [List.filled(16, '')]);
      }
    });
  }

  test('deleting an expense also clears its tenant link in column G', () async {
    http.Request? write;
    final client = MockClient((request) async {
      if (request.method == 'GET') {
        return http.Response(
            jsonEncode({
              'values': [
                ['target', 'room', 'REFUND', '10', '2026-01-01', '', 'tenant'],
              ]
            }),
            200);
      }
      write = request;
      return http.Response('{}', 200);
    });
    await http.runWithClient(() async {
      await GoogleSheetsService(
          accessToken: 't',
          sheetId: 'sheet',
          tokenProvider: () async => 't').deleteExpense('target');
    }, () => client);
    expect(Uri.decodeComponent(write!.url.path), endsWith('Expenses!A2:G2'));
    expect(jsonDecode(write!.body)['values'], [List.filled(7, '')]);
  });
}
