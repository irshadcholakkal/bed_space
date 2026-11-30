import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

/// Workspace tabs as rows of cells (header row first).
typedef WorkspaceTabs = Map<String, List<List<Object>>>;

/// A problem written for people, shown as is.
class RecoveryException implements Exception {
  final String message;
  const RecoveryException(this.message);
  @override
  String toString() => message;
}

/// Reads, checks and writes workspace data directly with the owner's Google
/// access. Runs in the app, so downloads and restores do not depend on a
/// server function.
///
/// The recovery file format matches the server's
/// (supabase/functions/workspace-backups/workbook.ts), so files made by
/// either can be restored by both.
class WorkspaceRecovery {
  static const _sheets = 'https://sheets.googleapis.com/v4/spreadsheets';
  static const _drive = 'https://www.googleapis.com/drive/v3/files';
  static const _spreadsheetMime = 'application/vnd.google-apps.spreadsheet';

  /// Column headers per tab, in sheet order.
  static const headers = <String, String>{
    'Buildings': 'building_id building_name address total_rooms',
    'Rooms':
        'room_id building_id room_number total_capacity lower_beds_count upper_beds_count lower_bed_rent upper_bed_rent utility_cost_monthly monthly_rent parent_room_id available media_json room_type',
    'Beds': 'bed_id room_id bed_type status',
    'Tenants':
        'tenant_id tenant_name phone building_id room_id bed_id rent_amount advance_amount joining_date rent_due_day active checkout_date monthly_discount monthly_extras customer_id room_history',
    'Payments': 'payment_id tenant_id amount payment_month paid_date discount label',
    'Expenses': 'id room_id expense_type amount date description tenant_id',
    'Bookings':
        'booking_id tenant_name phone building_id room_id bed_id move_in_date rent_amount advance_amount rent_paid payment_date rent_due_day status refund_amount customer_id',
  };
  static List<String> get tabNames => headers.keys.toList();
  static String _firstHeader(String tab) => headers[tab]!.split(' ').first;

  final String token;
  const WorkspaceRecovery(this.token);

  Map<String, String> get _auth =>
      {'Authorization': 'Bearer $token', 'Content-Type': 'application/json'};

  Future<Map<String, dynamic>> _get(Uri url) async {
    final response = await http
        .get(url, headers: _auth)
        .timeout(const Duration(seconds: 30));
    return _decode(response);
  }

  Future<Map<String, dynamic>> _post(Uri url, Object body) async {
    final response = await http
        .post(url, headers: _auth, body: jsonEncode(body))
        .timeout(const Duration(seconds: 60));
    return _decode(response);
  }

  static Map<String, dynamic> _decode(http.Response response) {
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw const RecoveryException(
          'Google access has expired. Reconnect Google in Settings and try again.');
    }
    if (response.statusCode == 404) {
      throw const RecoveryException(
          'The spreadsheet was not found in Google Drive.');
    }
    if (response.statusCode >= 400) {
      throw RecoveryException(
          response.statusCode == 429 || response.statusCode >= 500
              ? 'Google Sheets is busy right now. Try again in a minute.'
              : 'Google Sheets did not accept the request.');
    }
    return response.body.isEmpty
        ? {}
        : Map<String, dynamic>.from(jsonDecode(response.body) as Map);
  }

  Future<List<Map<String, dynamic>>> _sheetMetadata(String id) async {
    final data = await _get(Uri.parse('$_sheets/${Uri.encodeComponent(id)}'
        '?fields=sheets(properties(sheetId,title,sheetType,gridProperties(rowCount,columnCount)))'));
    return [
      for (final sheet in (data['sheets'] as List? ?? const []))
        Map<String, dynamic>.from((sheet as Map)['properties'] as Map)
    ];
  }

  /// Every workspace tab of [spreadsheetId], checked.
  Future<WorkspaceTabs> readTabs(String spreadsheetId) async {
    final metadata = await _sheetMetadata(spreadsheetId);
    final titles = tabNames
        .where((tab) => metadata.any((sheet) =>
            sheet['title'] == tab && (sheet['sheetType'] ?? 'GRID') == 'GRID'))
        .toList();
    if (tabNames.any((tab) => tab != 'Bookings' && !titles.contains(tab))) {
      throw const RecoveryException('A required workspace tab is missing.');
    }
    final query = [
      'valueRenderOption=UNFORMATTED_VALUE',
      for (final tab in titles) 'ranges=${Uri.encodeQueryComponent("'$tab'")}',
    ].join('&');
    final result = await _get(Uri.parse(
        '$_sheets/${Uri.encodeComponent(spreadsheetId)}/values:batchGet?$query'));
    final ranges = result['valueRanges'] as List? ?? const [];
    final tabs = <String, Object?>{
      for (var i = 0; i < titles.length; i++)
        titles[i]: i < ranges.length ? (ranges[i] as Map)['values'] : null,
    };
    // Workspaces created before bookings had six tabs.
    tabs.putIfAbsent('Bookings', () => [headers['Bookings']!.split(' ')]);
    return validateTabs(tabs);
  }

  /// Checks that [input] has every tab, the right first header, and only
  /// plain cell values.
  static WorkspaceTabs validateTabs(Object? input) {
    if (input is! Map || input.length != tabNames.length) {
      throw const RecoveryException(
          'The recovery data must include every workspace tab.');
    }
    final tabs = <String, List<List<Object>>>{};
    for (final tab in tabNames) {
      final rows = input[tab];
      final valid = rows is List &&
          rows.isNotEmpty &&
          rows.first is List &&
          (rows.first as List).isNotEmpty &&
          (rows.first as List).first == _firstHeader(tab) &&
          rows.every((row) =>
              row is List &&
              row.every((cell) =>
                  cell is String ||
                  cell is bool ||
                  (cell is num && cell.isFinite)));
      if (!valid) {
        throw RecoveryException('Invalid workspace data in the $tab tab.');
      }
      tabs[tab] = [
        for (final row in rows) [for (final cell in row as List) cell as Object]
      ];
    }
    return tabs;
  }

  static Map<String, dynamic> recoveryFile(String owner, WorkspaceTabs tabs) =>
      {
        'format': 'bed-space-recovery',
        'version': 1,
        'owner': owner,
        'tabs': tabs
      };

  static WorkspaceTabs readRecoveryFile(String owner, Object? file) {
    if (file is! Map ||
        file['format'] != 'bed-space-recovery' ||
        file['version'] != 1) {
      throw const RecoveryException('Choose a Bedspace recovery file (.json).');
    }
    if (file['owner'] != owner) {
      throw const RecoveryException(
          'This recovery file belongs to a different account.');
    }
    return validateTabs(file['tabs']);
  }

  /// Records per tab, not counting the header or blank rows.
  static Map<String, int> counts(WorkspaceTabs tabs) => {
        for (final tab in tabNames)
          tab: tabs[tab]!
              .skip(1)
              .where((row) => row.isNotEmpty && row.first != '')
              .length,
      };

  static Map<String, Object> _cell(Object cell) => switch (cell) {
        num value => {'numberValue': value},
        bool value => {'boolValue': value},
        _ => {'stringValue': '$cell'},
      };

  /// Replaces every workspace tab of [spreadsheetId] with [tabs] in one
  /// Sheets request, so a restore either fully applies or not at all.
  Future<void> replaceTabs(String spreadsheetId, WorkspaceTabs tabs) async {
    final metadata = await _sheetMetadata(spreadsheetId);
    final usedIds = {for (final sheet in metadata) sheet['sheetId'] as int};
    var nextId = 1;
    final requests = <Object>[];
    for (final tab in tabNames) {
      final rows = tabs[tab]!;
      final existing =
          metadata.where((sheet) => sheet['title'] == tab).firstOrNull;
      final grid = existing?['gridProperties'] as Map?;
      if (existing != null && grid == null) {
        throw RecoveryException('The $tab tab must be a grid.');
      }
      while (usedIds.contains(nextId)) {
        nextId++;
      }
      final sheetId = existing?['sheetId'] as int? ?? nextId++;
      final rowCount = [
        (grid?['rowCount'] as int?) ?? 1000,
        rows.length,
      ].reduce((a, b) => a > b ? a : b);
      final columnCount = rows.fold<int>(
          [(grid?['columnCount'] as int?) ?? 0, headers[tab]!.split(' ').length]
              .reduce((a, b) => a > b ? a : b),
          (width, row) => row.length > width ? row.length : width);
      final gridProperties = {'rowCount': rowCount, 'columnCount': columnCount};
      if (existing == null) {
        requests.add({
          'addSheet': {
            'properties': {
              'sheetId': sheetId,
              'title': tab,
              'gridProperties': gridProperties
            }
          }
        });
      } else if (grid!['rowCount'] != rowCount ||
          grid['columnCount'] != columnCount) {
        requests.add({
          'updateSheetProperties': {
            'properties': {
              'sheetId': sheetId,
              'gridProperties': gridProperties
            },
            'fields': 'gridProperties(rowCount,columnCount)',
          }
        });
      }
      // An explicit grid range clears stale values past the incoming rows.
      requests.add({
        'updateCells': {
          'range': {
            'sheetId': sheetId,
            'startRowIndex': 0,
            'endRowIndex': rowCount,
            'startColumnIndex': 0,
            'endColumnIndex': columnCount,
          },
          'rows': [
            for (final row in rows)
              {
                'values': [
                  for (final cell in row) {'userEnteredValue': _cell(cell)}
                ]
              }
          ],
          'fields': 'userEnteredValue',
        }
      });
    }
    await _post(
        Uri.parse('$_sheets/${Uri.encodeComponent(spreadsheetId)}:batchUpdate'),
        {'requests': requests});
  }

  /// The owner's weekly Backup spreadsheet, made by automatic backups.
  Future<String?> findWeeklyBackup(String owner) async {
    final query = {
      'q': "trashed = false and mimeType = '$_spreadsheetMime' and 'me' in owners "
          "and appProperties has { key='bedSpaceBackupOwner' and value='$owner' }",
      'fields': 'files(id)',
      'pageSize': '1',
      'orderBy': 'createdTime',
    };
    final result =
        await _get(Uri.parse(_drive).replace(queryParameters: query));
    final files = result['files'] as List? ?? const [];
    return files.isEmpty ? null : (files.first as Map)['id'] as String?;
  }
}
