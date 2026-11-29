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
      final writes = <String>[];
      final client = MockClient((request) async {
        if (request.method == 'GET') {
          return http.Response(
              jsonEncode({
                'values': [
                  [],
                  ['target', 'x', 'y', 'z'],
                ]
              }),
              200);
        }
        writes.add(request.url.path);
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
      expect(Uri.decodeComponent(writes.single), contains('3'));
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
