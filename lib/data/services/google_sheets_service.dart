/// Reads and writes the customer's own Google Sheet with the Sheets API.
///
/// The owner's requests go straight from the device to Google with their
/// access token (see [GoogleAuthService]). Only the employee-access and
/// backup Edge Functions read the sheet server-side, on the owner's behalf.
/// Writes normally arrive via the local
/// mutation queue (`SyncWorker`), so they must be safe to retry: records are
/// matched by ID, and new rows use the append API.
///
/// Which spreadsheet belongs to an account is stored in Supabase
/// (`storage_bindings`) in Supabase mode, so every device opens the same one.
/// In legacy mode it is remembered per device only.
library;

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../models/building_model.dart';
import '../models/room_model.dart';
import '../models/bed_model.dart';
import '../models/tenant_model.dart';
import '../models/payment_model.dart';
import '../models/expense_model.dart';
import '../models/booking_model.dart';
import 'google_auth_service.dart';
import 'saas_service.dart';

/// Google access is missing, expired or belongs to another account. Affects
/// every request equally, so queued changes should wait rather than fail.
class GoogleConnectionError extends StateError {
  GoogleConnectionError(super.message, {this.needsReconnect = true});

  /// False when Google could not be reached for now: the app retries by
  /// itself and the owner does not need to do anything.
  final bool needsReconnect;
}

/// A Sheets values request returned a non-200 status.
class SheetsApiException implements Exception {
  SheetsApiException(this.statusCode, this.message);
  final int statusCode;
  final String message;

  /// Only a 400 is specific to the request; auth, quota, missing-sheet and
  /// server errors affect the whole workspace and are worth retrying.
  bool get isRequestError => statusCode == 400;

  @override
  String toString() => 'Exception: $message';
}

class GoogleSheetsService {
  /// Locate or create a private customer-owned document folder.
  static Future<String> ensureDocumentFolder(String token, String customerId,
      {String? businessName}) async {
    final legacyName = 'Bedspace_$customerId';
    final name = businessName?.trim().isNotEmpty == true
        ? businessName!.trim()
        : legacyName;
    final previousName = '$name - Documents';
    final headers = {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json'
    };
    final uri = Uri.https('www.googleapis.com', '/drive/v3/files', {
      'q':
          "(name = '${_escapeDriveQuery(name)}' or name = '${_escapeDriveQuery(previousName)}' or name = '${_escapeDriveQuery(legacyName)}') and mimeType = 'application/vnd.google-apps.folder' and trashed = false",
      'fields': 'files(id)',
    });
    final found = await http
        .get(uri, headers: headers)
        .timeout(const Duration(seconds: 30));
    if (found.statusCode != 200) {
      throw Exception(
          'Could not access your Google Drive folder. Reconnect Google and retry.');
    }
    final files = jsonDecode(found.body)['files'] as List;
    if (files.isNotEmpty) return files.first['id'] as String;
    final created = await http
        .post(Uri.https('www.googleapis.com', '/drive/v3/files'),
            headers: headers,
            body: jsonEncode({
              'name': name,
              'mimeType': 'application/vnd.google-apps.folder'
            }))
        .timeout(const Duration(seconds: 30));
    if (created.statusCode != 200 && created.statusCode != 201) {
      throw Exception('Could not create your private Drive folder.');
    }
    return jsonDecode(created.body)['id'] as String;
  }

  final String accessToken;
  final String sheetId;
  final Future<String?> Function()? tokenProvider;
  final String? _accountOwner;
  Future<void>? _bookingsReady;
  Future<void>? _roomMediaReady;
  final Map<String, Future<void>> _columnsReady = {};
  static const _bookingColumns = [
    'booking_id',
    'tenant_name',
    'phone',
    'building_id',
    'room_id',
    'bed_id',
    'move_in_date',
    'rent_amount',
    'advance_amount',
    'rent_paid',
    'payment_date',
    'rent_due_day',
    'status',
    'refund_amount',
    'customer_id',
  ];

  GoogleSheetsService({
    required this.accessToken,
    required this.sheetId,
    this.tokenProvider,
  }) : _accountOwner = SaasService.userId;

  static const String _baseUrl =
      'https://sheets.googleapis.com/v4/spreadsheets';

  /// Google access tokens last about an hour; renew well before that.
  static const _legacyTokenLifetime = Duration(minutes: 45);
  static const _legacyRetryDelay = Duration(minutes: 5);
  static (String, DateTime)? _legacyRenewed;
  static DateTime? _legacyRetryAfter;
  static Future<String?>? _legacyRenewal;

  /// Silent Google sign-in, used to renew access outside Supabase mode.
  @visibleForTesting
  static Future<String?> Function() legacyRenew =
      () => GoogleAuthService().signInSilently();
  @visibleForTesting
  static DateTime Function() clock = DateTime.now;

  /// Forget renewed access, e.g. when the Google account signs out.
  static void resetLegacyToken() {
    _legacyRenewed = null;
    _legacyRetryAfter = null;
    _legacyRenewal = null;
  }

  /// Outside Supabase mode nothing else renews Google access, so a workspace
  /// open for over an hour would keep sending an expired token. Renew it
  /// silently (shared by every instance) before it expires.
  Future<String> _legacyAccessToken() async {
    final renewed = _legacyRenewed;
    final now = clock();
    if (renewed != null && now.difference(renewed.$2) < _legacyTokenLifetime) {
      return renewed.$1;
    }
    // Best available token if renewal is unavailable (e.g. no silent sign-in).
    final fallback = renewed?.$1 ?? accessToken;
    if (_legacyRetryAfter != null && now.isBefore(_legacyRetryAfter!)) {
      return fallback;
    }
    final token = await (_legacyRenewal ??= _renewLegacyToken());
    if (token != null && token.isNotEmpty) {
      _legacyRenewed = (token, clock());
      _legacyRetryAfter = null;
      return token;
    }
    // Try again in a few minutes rather than on every request.
    _legacyRetryAfter = clock().add(_legacyRetryDelay);
    return fallback;
  }

  static Future<String?> _renewLegacyToken() async {
    // Re-wrap so the future is a true Future<String?>: a renewer that only
    // throws is a Future<Never>, which rejects the null onTimeout result.
    Future<String?> renewal() async => legacyRenew();
    try {
      return await renewal()
          .timeout(const Duration(seconds: 15), onTimeout: () => null);
    } catch (_) {
      return null; // e.g. no signed-in Google account on this device
    } finally {
      _legacyRenewal = null;
    }
  }

  Future<Map<String, String>> get _headers async {
    String? token = accessToken;
    if (tokenProvider != null) {
      token = await tokenProvider!();
    } else if (!SaasService.configured) {
      token = await _legacyAccessToken();
    } else {
      if (_accountOwner == null || _accountOwner != SaasService.userId) {
        throw GoogleConnectionError(
            'The workspace account changed. Reopen the workspace.');
      }
      token = await GoogleAuthService().signInSilently();
      if (_accountOwner != SaasService.userId) {
        throw GoogleConnectionError('The workspace account changed.');
      }
    }
    if (token == null || token.isEmpty) {
      if (SaasService.configured &&
          tokenProvider == null &&
          GoogleAuthService.renewalStuck &&
          !GoogleAuthService.needsReconnect) {
        throw GoogleConnectionError(
            'Google access could not be renewed automatically. Your changes '
            'are saved on this device. Reconnect Google to resume syncing.');
      }
      if (SaasService.configured &&
          tokenProvider == null &&
          !GoogleAuthService.needsReconnect) {
        throw GoogleConnectionError(
            'Could not reach Google right now. Your changes are saved and will sync automatically.',
            needsReconnect: false);
      }
      throw GoogleConnectionError(
          'Google connection needs renewal. Your account and local changes are saved. Reconnect Google to sync.');
    }
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json'
    };
  }

  /// Search for a sheet with a specific title in the user's Google Drive
  static String _escapeDriveQuery(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll("'", r"\'");

  static Future<String?> findSheetByTitle(
      String accessToken, String title) async {
    try {
      final url = Uri.https('www.googleapis.com', '/drive/v3/files', {
        'q':
            "name = '${_escapeDriveQuery(title)}' and mimeType = 'application/vnd.google-apps.spreadsheet' and trashed = false",
        'fields': 'files(id)',
      });

      final response = await http.get(
        url,
        headers: {
          'Authorization': 'Bearer $accessToken',
        },
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final List<dynamic> files = data['files'] ?? [];
        if (files.isNotEmpty) {
          return files.first['id'] as String;
        }
        return null;
      } else {
        throw Exception('Failed to search for sheet: ${response.body}');
      }
    } catch (e) {
      throw Exception('Error searching for sheet: $e');
    }
  }

  /// Create a new Google Sheet with required tabs
  static Future<String> createSheet(
      String accessToken, String sheetName) async {
    try {
      // Create spreadsheet structure
      final spreadsheet = {
        'properties': {'title': sheetName},
        'sheets': [
          {
            'properties': {
              'title': 'Bookings',
              'gridProperties': {'rowCount': 1000, 'columnCount': 20}
            }
          },
          {
            'properties': {
              'title': 'Buildings',
              'gridProperties': {'rowCount': 1000, 'columnCount': 10}
            }
          },
          {
            'properties': {
              'title': 'Rooms',
              'gridProperties': {'rowCount': 1000, 'columnCount': 14}
            }
          },
          {
            'properties': {
              'title': 'Beds',
              'gridProperties': {'rowCount': 1000, 'columnCount': 10}
            }
          },
          {
            'properties': {
              'title': 'Tenants',
              'gridProperties': {'rowCount': 1000, 'columnCount': 16}
            }
          },
          {
            'properties': {
              'title': 'Payments',
              'gridProperties': {'rowCount': 1000, 'columnCount': 10}
            }
          },
          {
            'properties': {
              'title': 'Expenses',
              'gridProperties': {'rowCount': 1000, 'columnCount': 10}
            }
          },
        ],
      };

      final response = await http
          .post(
            Uri.parse(_baseUrl),
            headers: {
              'Authorization': 'Bearer $accessToken',
              'Content-Type': 'application/json',
            },
            body: jsonEncode(spreadsheet),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final sheetId = data['spreadsheetId'];

        // Initialize headers for each sheet
        final service = GoogleSheetsService(
          accessToken: accessToken,
          sheetId: sheetId,
          // Setup already validated this token. Initialize all tabs with the
          // same credential instead of renewing it again for every header row.
          tokenProvider: () async => accessToken,
        );

        await service._initializeSheetHeaders();

        return sheetId;
      } else {
        throw Exception('Failed to create sheet: ${response.body}');
      }
    } catch (e) {
      throw Exception('Error creating sheet: $e');
    }
  }

  /// Initialize headers for all sheets
  Future<void> _initializeSheetHeaders() async {
    final headers = {
      'Bookings': _bookingColumns,
      'Buildings': ['building_id', 'building_name', 'address', 'total_rooms'],
      'Rooms': [
        'room_id',
        'building_id',
        'room_number',
        'total_capacity',
        'lower_beds_count',
        'upper_beds_count',
        'lower_bed_rent',
        'upper_bed_rent',
        'utility_cost_monthly',
        'monthly_rent',
        'parent_room_id',
        'available',
        'media_json',
        'room_type'
      ],
      'Beds': ['bed_id', 'room_id', 'bed_type', 'status'],
      'Tenants': [
        'tenant_id',
        'tenant_name',
        'phone',
        'building_id',
        'room_id',
        'bed_id',
        'rent_amount',
        'advance_amount',
        'joining_date',
        'rent_due_day',
        'active',
        'checkout_date',
        'monthly_discount',
        'monthly_extras',
        'customer_id',
        'room_history',
      ],
      'Payments': [
        'payment_id',
        'tenant_id',
        'amount',
        'payment_month',
        'paid_date',
        'discount',
        'label'
      ],
      'Expenses': [
        'id',
        'room_id',
        'expense_type',
        'amount',
        'date',
        'description',
        'tenant_id'
      ],
    };

    for (final entry in headers.entries) {
      await _writeRange(entry.key,
          'A1:${_getColumnLetter(entry.value.length)}1', [entry.value]);
    }
  }

  String _getColumnLetter(int column) {
    String result = '';
    while (column > 0) {
      column--;
      result = String.fromCharCode(65 + (column % 26)) + result;
      column ~/= 26;
    }
    return result;
  }

  /// Write data to a range in the sheet
  Future<void> _writeRange(
      String sheetName, String range, List<List<dynamic>> values) async {
    final url =
        '$_baseUrl/$sheetId/values/$sheetName!$range?valueInputOption=RAW';

    final response = await _send((headers) => http
        .put(
          Uri.parse(url),
          headers: headers,
          body: jsonEncode({'values': values}),
        )
        .timeout(const Duration(seconds: 30)));

    if (response.statusCode != 200) {
      throw SheetsApiException(
          response.statusCode, 'Failed to write to sheet: ${response.body}');
    }
  }

  /// Let Sheets choose the row so concurrent collectors can append safely.
  Future<void> _appendRow(
      String sheetName, String range, List<dynamic> row) async {
    final url = '$_baseUrl/$sheetId/values/$sheetName!$range:append'
        '?valueInputOption=RAW&insertDataOption=INSERT_ROWS';
    final response = await _send((headers) => http
        .post(Uri.parse(url),
            headers: headers,
            body: jsonEncode({
              'values': [row]
            }))
        .timeout(const Duration(seconds: 30)));
    if (response.statusCode != 200) {
      throw SheetsApiException(
          response.statusCode, 'Failed to append to sheet: ${response.body}');
    }
  }

  /// Sends a request with a Google token. If Google rejects the token (it
  /// was revoked or expired early), renews it once and retries.
  Future<http.Response> _send(
      Future<http.Response> Function(Map<String, String> headers)
          request) async {
    final response = await request(await _headers);
    if (response.statusCode != 401 || tokenProvider != null) return response;
    GoogleAuthService.forgetAccessToken();
    return request(await _headers);
  }

  /// Read data from a range in the sheet
  Future<List<List<String>>> _readRange(String sheetName, String range) async {
    final url = '$_baseUrl/$sheetId/values/$sheetName!$range';

    final response = await _send((headers) => http.get(Uri.parse(url),
            headers: {
              ...headers,
              'Cache-Control': 'no-cache'
            }).timeout(const Duration(seconds: 30)));

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      final List<dynamic> values = data['values'] ?? [];
      return values
          .map((row) => (row as List<dynamic>)
              .map((cell) => cell?.toString() ?? '')
              .toList())
          .toList()
          .cast<List<String>>();
    } else {
      throw SheetsApiException(
          response.statusCode, 'Failed to read from sheet: ${response.body}');
    }
  }

  // Buildings CRUD
  Future<void> _ensureBookingsSheet() {
    return _bookingsReady ??=
        _prepareBookingsSheet().catchError((Object error) {
      _bookingsReady = null;
      throw error;
    });
  }

  Future<Map<String, dynamic>?> _bookingSheetProperties() async {
    final response = await http
        .get(Uri.parse('$_baseUrl/$sheetId?fields=sheets.properties'),
            headers: await _headers)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw StateError('Could not access booking records in Sheets.');
    }
    final sheets = jsonDecode(response.body)['sheets'] as List? ?? [];
    return sheets
        .map((sheet) => sheet['properties'] as Map<String, dynamic>)
        .where((properties) => properties['title'] == 'Bookings')
        .firstOrNull;
  }

  Future<void> _prepareBookingsSheet() async {
    var properties = await _bookingSheetProperties();
    if (properties == null) {
      final response = await http
          .post(Uri.parse('$_baseUrl/$sheetId:batchUpdate'),
              headers: await _headers,
              body: jsonEncode({
                'requests': [
                  {
                    'addSheet': {
                      'properties': {'title': 'Bookings'}
                    }
                  }
                ]
              }))
          .timeout(const Duration(seconds: 30));
      // Another device may have created the tab while this request was in flight.
      if (response.statusCode != 200) {
        properties = await _bookingSheetProperties();
        if (properties == null) {
          throw StateError('Could not create the Bookings tab in Sheets.');
        }
      }
    }
    if (properties != null) {
      await _ensureGridWidth('Bookings', properties, _bookingColumns.length);
    }
    await _writeRange('Bookings', 'A1:O1', [_bookingColumns]);
  }

  Future<List<BookingModel>> getBookings() async {
    await _ensureBookingsSheet();
    final rows = await _readRange('Bookings', 'A2:O');
    return rows
        .where((row) => row.isNotEmpty && row.first.isNotEmpty)
        .map((row) {
      return BookingModel.fromJson({
        for (var i = 0; i < _bookingColumns.length; i++)
          _bookingColumns[i]: i < row.length ? row[i] : '',
      });
    }).toList();
  }

  Future<void> saveBooking(BookingModel booking) async {
    await _ensureBookingsSheet();
    final rows = await _readRange('Bookings', 'A:O');
    final index = rows
        .indexWhere((row) => row.isNotEmpty && row.first == booking.bookingId);
    final json = booking.toJson();
    final values = _bookingColumns.map((column) => json[column]).toList();
    if (index < 0) {
      await _appendRow('Bookings', 'A:O', values);
    } else {
      final row = index + 1;
      final previous = rows[index];
      if (booking.customerId == null && previous.length > 14) {
        values[14] = previous[14];
      }
      await _writeRange('Bookings', 'A$row:O$row', [values]);
    }
  }

  Future<List<BuildingModel>> getBuildings() async {
    final rows = await _readRange('Buildings', 'A2:D');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return BuildingModel.fromJson({
        'building_id': row[0],
        'building_name': row.length > 1 ? row[1] : '',
        'address': row.length > 2 ? row[2] : '',
        'total_rooms': row.length > 3 ? row[3] : '0',
      });
    }).toList();
  }

  Future<void> addBuilding(BuildingModel building) async {
    final rows = await _readRange('Buildings', 'A:D');
    final newRow = [
      (building.buildingId != null && building.buildingId!.isNotEmpty)
          ? building.buildingId!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      building.buildingName,
      building.address,
      building.totalRooms.toString(),
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      // Append so concurrent writers never claim the same row number.
      await _appendRow('Buildings', 'A:D', newRow);
    } else {
      final rowNumber = existing + 1;
      await _writeRange('Buildings', 'A$rowNumber:D$rowNumber', [newRow]);
    }
  }

  // Rooms CRUD
  Future<void> _ensureRoomMediaColumn() {
    return _roomMediaReady ??=
        _prepareRoomMediaColumn().catchError((Object error) {
      _roomMediaReady = null;
      throw error;
    });
  }

  Future<void> _prepareRoomMediaColumn() async {
    final response = await http
        .get(Uri.parse('$_baseUrl/$sheetId?fields=sheets.properties'),
            headers: await _headers)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw StateError('Could not access room media in Sheets.');
    }
    final sheets = jsonDecode(response.body)['sheets'] as List? ?? [];
    final room = sheets
        .where((sheet) => sheet['properties']['title'] == 'Rooms')
        .firstOrNull;
    if (room == null) {
      throw StateError('The Rooms tab is missing from your spreadsheet.');
    }
    final properties = room['properties'];
    if ((properties['gridProperties']?['columnCount'] as int? ?? 0) < 14) {
      final expanded = await http
          .post(Uri.parse('$_baseUrl/$sheetId:batchUpdate'),
              headers: await _headers,
              body: jsonEncode({
                'requests': [
                  {
                    'updateSheetProperties': {
                      'properties': {
                        'sheetId': properties['sheetId'],
                        'gridProperties': {'columnCount': 14}
                      },
                      'fields': 'gridProperties.columnCount'
                    }
                  }
                ]
              }))
          .timeout(const Duration(seconds: 30));
      if (expanded.statusCode != 200) {
        throw StateError('Could not add room media storage to Sheets.');
      }
    }
    await _writeRange('Rooms', 'M1', [
      ['media_json', 'room_type']
    ]);
  }

  /// Older workspaces get the newer last columns and headers:
  /// Tenants M:P contain rent adjustments, customer ID and room history.
  /// Payments F:G = discount, label.
  Future<void> _ensureLatestColumns(String tab) {
    return _columnsReady[tab] ??=
        _prepareLatestColumns(tab).catchError((Object error) {
      _columnsReady.remove(tab);
      throw error;
    });
  }

  Future<void> _prepareLatestColumns(String tab) async {
    final (columns, cells, header) = tab == 'Tenants'
        ? (
            16,
            'M1:P1',
            [
              'monthly_discount',
              'monthly_extras',
              'customer_id',
              'room_history'
            ]
          )
        : (7, 'F1:G1', ['discount', 'label']);
    final response = await http
        .get(Uri.parse('$_baseUrl/$sheetId?fields=sheets.properties'),
            headers: await _headers)
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200) {
      throw StateError('Could not access the $tab tab in Sheets.');
    }
    final sheets = jsonDecode(response.body)['sheets'] as List? ?? [];
    final sheet =
        sheets.where((s) => s['properties']['title'] == tab).firstOrNull;
    if (sheet == null) {
      throw StateError('The $tab tab is missing from your spreadsheet.');
    }
    await _ensureGridWidth(tab, sheet['properties'], columns);
    final current = await _readRange(tab, cells);
    if (current.isEmpty ||
        current.first.isEmpty ||
        current.first.join(',') != header.join(',')) {
      await _writeRange(tab, cells, [header]);
    }
  }

  Future<void> _ensureGridWidth(
      String tab, Map<String, dynamic> properties, int columns) async {
    final width = properties['gridProperties']?['columnCount'] as int?;
    if (width == null || width >= columns) return;
    final expanded = await http
        .post(Uri.parse('$_baseUrl/$sheetId:batchUpdate'),
            headers: await _headers,
            body: jsonEncode({
              'requests': [
                {
                  'appendDimension': {
                    'sheetId': properties['sheetId'],
                    'dimension': 'COLUMNS',
                    'length': columns - width,
                  }
                }
              ]
            }))
        .timeout(const Duration(seconds: 30));
    if (expanded.statusCode != 200) {
      throw StateError('Could not add new columns to the $tab tab.');
    }
  }

  Future<List<RoomModel>> getRooms() async {
    await _ensureRoomMediaColumn();
    final rows = await _readRange('Rooms', 'A2:N');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return RoomModel.fromJson({
        'room_id': row[0],
        'building_id': row.length > 1 ? row[1] : '',
        'room_number': row.length > 2 ? row[2] : '',
        'total_capacity': row.length > 3 ? row[3] : '0',
        'lower_beds_count': row.length > 4 ? row[4] : '0',
        'upper_beds_count': row.length > 5 ? row[5] : '0',
        'lower_bed_rent': row.length > 6 ? row[6] : '0',
        'upper_bed_rent': row.length > 7 ? row[7] : '0',
        'utility_cost_monthly': row.length > 8 ? row[8] : '0',
        'monthly_rent': row.length > 9 ? row[9] : '0',
        'parent_room_id': row.length > 10 ? row[10] : null,
        'available': row.length > 11 ? row[11] : 'TRUE',
        'media_json': row.length > 12 ? row[12] : '[]',
        'room_type': row.length > 13 ? row[13] : 'bedspace',
      });
    }).toList();
  }

  Future<void> addRoom(RoomModel room) async {
    await _ensureRoomMediaColumn();
    await _writeRange('Rooms', 'K1', [
      ['parent_room_id', 'available']
    ]);
    final rows = await _readRange('Rooms', 'A:N');
    final newRow = [
      (room.roomId != null && room.roomId!.isNotEmpty)
          ? room.roomId!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      room.buildingId,
      room.roomNumber,
      room.totalCapacity.toString(),
      room.lowerBedsCount.toString(),
      room.upperBedsCount.toString(),
      room.lowerBedRent.toString(),
      room.upperBedRent.toString(),
      room.utilityCostMonthly.toString(),
      room.monthlyRent.toString(),
      room.parentRoomId ?? '',
      room.available ? 'TRUE' : 'FALSE',
      room.toJson()['media_json'],
      room.roomType.name,
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      // Append so concurrent writers never claim the same row number.
      await _appendRow('Rooms', 'A:N', newRow);
    } else {
      final rowNumber = existing + 1;
      await _writeRange('Rooms', 'A$rowNumber:N$rowNumber', [newRow]);
    }
  }

  // Beds CRUD
  Future<List<BedModel>> getBeds() async {
    final rows = await _readRange('Beds', 'A2:D');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return BedModel.fromJson({
        'bed_id': row[0],
        'room_id': row.length > 1 ? row[1] : '',
        'bed_type': row.length > 2 ? row[2] : 'LOWER',
        'status': row.length > 3 ? row[3] : 'VACANT',
      });
    }).toList();
  }

  Future<void> addBed(BedModel bed) async {
    final rows = await _readRange('Beds', 'A:D');
    final newRow = [
      (bed.bedId != null && bed.bedId!.isNotEmpty)
          ? bed.bedId!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      bed.roomId,
      bed.bedType == BedType.lower ? 'LOWER' : 'UPPER',
      bed.status == BedStatus.vacant ? 'VACANT' : 'OCCUPIED',
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      // Append so concurrent writers never claim the same row number.
      await _appendRow('Beds', 'A:D', newRow);
    } else {
      final rowNumber = existing + 1;
      await _writeRange('Beds', 'A$rowNumber:D$rowNumber', [newRow]);
    }
  }

  Future<void> updateBedStatus(String bedId, BedStatus status) async {
    final rows = await _readRange('Beds', 'A2:D');
    final index = rows.indexWhere((row) => row.isNotEmpty && row[0] == bedId);
    if (index < 0) throw StateError('Bed $bedId is missing from Sheets.');
    await _writeRange('Beds', 'D${index + 2}', [
      [status == BedStatus.vacant ? 'VACANT' : 'OCCUPIED']
    ]);
  }

  Future<void> deleteBed(String bedId) async {
    final rows = await _readRange('Beds', 'A2:D');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == bedId) {
        await _writeRange('Beds', 'A${i + 2}:D${i + 2}', [
          ['', '', '', '']
        ]);
        break;
      }
    }
  }

  // Tenants CRUD
  Future<List<TenantModel>> getTenants() async {
    await _ensureLatestColumns('Tenants');
    final rows = await _readRange('Tenants', 'A2:P');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return TenantModel.fromJson({
        'tenant_id': row[0],
        'tenant_name': row.length > 1 ? row[1] : '',
        'phone': row.length > 2 ? row[2] : '',
        'building_id': row.length > 3 ? row[3] : '',
        'room_id': row.length > 4 ? row[4] : '',
        'bed_id': row.length > 5 ? row[5] : '',
        'rent_amount': row.length > 6 ? row[6] : '0',
        'advance_amount': row.length > 7 ? row[7] : '0',
        'joining_date': row.length > 8
            ? row[8]
            : DateTime.now().toIso8601String().split('T')[0],
        'rent_due_day': row.length > 9 ? row[9] : '1',
        'active': row.length > 10 ? row[10] : 'TRUE',
        'checkout_date': row.length > 11 ? row[11] : '',
        'monthly_discount': row.length > 12 ? row[12] : '0',
        'monthly_extras': row.length > 13 ? row[13] : '[]',
        'customer_id': row.length > 14 ? row[14] : '',
        'room_history': row.length > 15 ? row[15] : '[]',
      });
    }).toList();
  }

  Future<void> addTenant(TenantModel tenant) async {
    await _ensureLatestColumns('Tenants');
    final rows = await _readRange('Tenants', 'A:P');
    final newRow = [
      (tenant.tenantId != null && tenant.tenantId!.isNotEmpty)
          ? tenant.tenantId!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      tenant.tenantName,
      tenant.phone,
      tenant.buildingId,
      tenant.roomId,
      tenant.bedId,
      tenant.rentAmount.toString(),
      tenant.advanceAmount.toString(),
      tenant.joiningDate.toIso8601String().split('T')[0],
      tenant.rentDueDay.toString(),
      tenant.active ? 'TRUE' : 'FALSE',
      tenant.checkoutDate?.toIso8601String().split('T')[0] ?? '',
      tenant.monthlyDiscount.toString(),
      MonthlyExtra.encode(tenant.monthlyExtras),
      tenant.customerId ?? '',
      TenantLocation.encode(tenant.roomHistory),
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      await _appendRow('Tenants', 'A:P', newRow);
    } else {
      final previous = rows[existing];
      if (tenant.customerId == null && previous.length > 14) {
        newRow[14] = previous[14];
      }
      if (tenant.roomHistory.isEmpty && previous.length > 15) {
        newRow[15] = previous[15];
      }
      final rowNumber = existing + 1;
      await _writeRange('Tenants', 'A$rowNumber:P$rowNumber', [newRow]);
    }
  }

  // Payments CRUD
  Future<List<PaymentModel>> getPayments() async {
    await _ensureLatestColumns('Payments');
    final rows = await _readRange('Payments', 'A2:G');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return PaymentModel.fromJson({
        'payment_id': row[0],
        'tenant_id': row.length > 1 ? row[1] : '',
        'amount': row.length > 2 ? row[2] : '0',
        'payment_month': row.length > 3 ? row[3] : '',
        'paid_date': row.length > 4
            ? row[4]
            : DateTime.now().toIso8601String().split('T')[0],
        'discount': row.length > 5 ? row[5] : '0',
        'label': row.length > 6 ? row[6] : '',
      });
    }).toList();
  }

  Future<void> addPayment(PaymentModel payment) async {
    await _ensureLatestColumns('Payments');
    final rows = await _readRange('Payments', 'A:G');
    final newRow = [
      (payment.paymentId != null && payment.paymentId!.isNotEmpty)
          ? payment.paymentId!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      payment.tenantId,
      payment.amount.toString(),
      payment.paymentMonth,
      payment.paidDate.toIso8601String().split('T')[0],
      payment.discount.toString(),
      payment.label,
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      await _appendRow('Payments', 'A:G', newRow);
    } else {
      final rowNumber = existing + 1;
      await _writeRange('Payments', 'A$rowNumber:G$rowNumber', [newRow]);
    }
  }

  // --- Expenses CRUD ---
  Future<List<ExpenseModel>> getExpenses() async {
    final rows = await _readRange('Expenses', 'A2:G');
    return rows.where((row) => row.isNotEmpty && row[0].isNotEmpty).map((row) {
      return ExpenseModel.fromJson({
        'id': row[0],
        'room_id': row.length > 1 ? row[1] : '',
        'expense_type': row.length > 2 ? row[2] : 'OTHER',
        'amount': row.length > 3 ? double.tryParse(row[3]) ?? 0.0 : 0.0,
        'date': row.length > 4 ? row[4] : DateTime.now().toIso8601String(),
        'description': row.length > 5 ? row[5] : '',
        'tenant_id': row.length > 6 ? row[6] : '',
      });
    }).toList();
  }

  Future<void> addExpense(ExpenseModel expense) async {
    final rows = await _readRange('Expenses', 'A:G');
    final newRow = [
      (expense.id != null && expense.id!.isNotEmpty)
          ? expense.id!
          : DateTime.now().millisecondsSinceEpoch.toString(),
      expense.roomId,
      expense.expenseType.toString().split('.').last.toUpperCase(),
      expense.amount.toString(),
      expense.date.toIso8601String(),
      expense.description ?? '',
      expense.tenantId ?? '',
    ];
    final existing =
        rows.indexWhere((row) => row.isNotEmpty && row[0] == newRow[0]);
    if (existing < 0) {
      // Append so concurrent writers never claim the same row number.
      await _appendRow('Expenses', 'A:G', newRow);
    } else {
      final rowNumber = existing + 1;
      await _writeRange('Expenses', 'A$rowNumber:G$rowNumber', [newRow]);
    }
  }

  Future<void> deleteExpense(String expenseId) async {
    final rows = await _readRange('Expenses', 'A2:G');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == expenseId) {
        await _writeRange('Expenses', 'A${i + 2}:G${i + 2}', [
          ['', '', '', '', '', '', ''] // A:G, including tenant_id
        ]);
        break;
      }
    }
  }

  // Update methods
  Future<void> updateBuilding(BuildingModel building) async {
    if (building.buildingId == null) return;
    await addBuilding(building);
  }

  Future<void> updateRoom(RoomModel room) async {
    if (room.roomId == null) return;
    await addRoom(room);
  }

  Future<void> updateTenant(TenantModel tenant) async {
    if (tenant.tenantId == null) return;
    await addTenant(tenant);
  }

  // Delete methods (mark as empty row)
  Future<void> deleteBuilding(String buildingId) async {
    final rows = await _readRange('Buildings', 'A2:D');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == buildingId) {
        await _writeRange('Buildings', 'A${i + 2}:D${i + 2}', [
          ['', '', '', '']
        ]);
        break;
      }
    }
  }

  Future<void> deleteRoom(String roomId) async {
    await _ensureRoomMediaColumn();
    final rows = await _readRange('Rooms', 'A2:N');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == roomId) {
        await _writeRange('Rooms', 'A${i + 2}:N${i + 2}', [
          ['', '', '', '', '', '', '', '', '', '', '', '', '', '']
        ]);
        break;
      }
    }
  }

  Future<void> deleteTenant(String tenantId) async {
    await _ensureLatestColumns('Tenants');
    final rows = await _readRange('Tenants', 'A2:P');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == tenantId) {
        await _writeRange(
            'Tenants', 'A${i + 2}:P${i + 2}', [List.filled(16, '')]);
        break;
      }
    }
  }

  Future<void> deleteBooking(String bookingId) async {
    await _ensureBookingsSheet();
    final rows = await _readRange('Bookings', 'A2:O');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == bookingId) {
        await _writeRange('Bookings', 'A${i + 2}:O${i + 2}',
            [List.filled(_bookingColumns.length, '')]);
        break;
      }
    }
  }

  Future<void> deletePayment(String paymentId) async {
    final rows = await _readRange('Payments', 'A2:G');
    for (int i = 0; i < rows.length; i++) {
      if (rows[i].isNotEmpty && rows[i][0] == paymentId) {
        await _writeRange('Payments', 'A${i + 2}:G${i + 2}', [
          ['', '', '', '', '', '', '']
        ]);
        break;
      }
    }
  }

  // Helper: Get tenant by ID
  Future<TenantModel?> getTenantById(String tenantId) async {
    final tenants = await getTenants();
    try {
      return tenants.firstWhere((t) => t.tenantId == tenantId);
    } catch (e) {
      return null;
    }
  }

  // Helper: Get payments by tenant ID
  Future<List<PaymentModel>> getPaymentsByTenantId(String tenantId) async {
    final payments = await getPayments();
    return payments.where((p) => p.tenantId == tenantId).toList();
  }

  // Helper: Calculate rent balance for a tenant
  Future<Map<String, dynamic>> getTenantRentBalance(String tenantId) async {
    final tenant = await getTenantById(tenantId);
    if (tenant == null) {
      return {
        'totalDue': 0.0,
        'totalPaid': 0.0,
        'balance': 0.0,
        'payments': []
      };
    }

    final payments = await getPaymentsByTenantId(tenantId);
    final now = DateTime.now();

    // Calculate months from joining date to current month
    final joiningDate = tenant.joiningDate;
    final startMonth = DateTime(joiningDate.year, joiningDate.month);
    final currentMonth = DateTime(now.year, now.month);

    int monthsCount = 0;
    DateTime month = startMonth;
    while (
        month.isBefore(currentMonth) || month.isAtSameMomentAs(currentMonth)) {
      monthsCount++;
      month = DateTime(month.year, month.month + 1);
    }

    final totalDue = tenant.rentAmount * monthsCount;
    final totalPaid = payments.fold<double>(0, (sum, p) => sum + p.amount);
    final balance = totalDue - totalPaid;

    return {
      'totalDue': totalDue,
      'totalPaid': totalPaid,
      'balance': balance,
      'payments': payments,
      'tenant': tenant,
    };
  }
}
