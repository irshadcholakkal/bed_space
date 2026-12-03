import '../models/booking_model.dart';
import 'dart:developer' as developer;
import 'package:flutter/foundation.dart';
import 'dart:async';
import 'dart:convert';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;
import '../models/building_model.dart';
import '../models/room_model.dart';
import '../models/tenant_model.dart';
import '../models/payment_model.dart';
import '../models/bed_model.dart';
import '../models/expense_model.dart';
import '../services/google_sheets_service.dart';
import '../services/local_database_service.dart';
import 'sheet_repository.dart';
import '../services/saas_service.dart';

class SyncWorker {
  static final SyncWorker _instance = SyncWorker._internal();
  factory SyncWorker() => _instance;
  SyncWorker._internal();

  Future<bool>? _processing;

  Future<bool> processQueue(
      {GoogleSheetsService? sheetsService,
      LocalDatabaseService? localService}) {
    return _processing ??= _processQueue(sheetsService, localService)
        .whenComplete(() => _processing = null);
  }

  Future<bool> _processQueue(GoogleSheetsService? sheetsService,
      LocalDatabaseService? localService) async {
    if (SaasService.configured && SaasService.userId == null) return false;

    try {
      // Check connectivity
      if (await isOffline()) return false;

      if (sheetsService == null || localService == null) {
        final sheetRepo = SheetRepository();
        final sheetId = await sheetRepo.getSheetId();
        final token = await sheetRepo.getToken();
        if (sheetId == null || token == null) return false;
        await LocalDatabaseService.selectWorkspace(sheetId);
        localService = LocalDatabaseService();
        sheetsService =
            GoogleSheetsService(accessToken: token, sheetId: sheetId);
      }

      var parked = false;
      while (true) {
        final queue = await localService.getMutationQueue();
        if (queue.isEmpty) {
          lastError = null;
          return !parked;
        }

        for (final item in queue) {
          try {
            await _applyMutation(item, sheetsService);
            await localService.removeFromQueue(item['id']);
          } catch (e) {
            developer.log('Mutation processing failed: $e');
            lastError = e;
            // Offline, expired Google access or quota: every change would fail
            // the same way, so wait without counting it against this change.
            if (isTransientSyncError(e)) return false;
            final attempts = ((item['retry_count'] as int?) ?? 0) + 1;
            if (attempts < maxMutationAttempts) {
              await localService.updateMutationRetryCount(item['id'], attempts);
              return false;
            }
            // Sheets keeps rejecting this change; set it aside so the rest of
            // the queue (and remote refreshes) are no longer blocked by it.
            await localService
                .parkMutation({...item, 'retry_count': attempts}, '$e');
            parked = true;
          }
        }
      }
    } catch (e) {
      developer.log('SyncWorker Error: $e');
      return false;
    }
  }

  /// Why the most recent change could not be sent, for the sync status bar.
  /// Cleared when the queue drains.
  static Object? lastError;

  /// Whether the device reports no network. Replaceable in tests.
  static Future<bool> Function() isOffline = () async =>
      (await Connectivity().checkConnectivity())
          .contains(ConnectivityResult.none);

  /// Failed attempts before a change is moved to `failed_mutations`.
  static const maxMutationAttempts = 5;

  /// Errors that say nothing about the change itself and affect every request.
  @visibleForTesting
  static bool isTransientSyncError(Object error) =>
      error is GoogleConnectionError ||
      error is TimeoutException ||
      error is http.ClientException ||
      (error is SheetsApiException && !error.isRequestError);

  @visibleForTesting
  Future<bool> processMutation(
      Map<String, dynamic> item, GoogleSheetsService sheetsService) async {
    try {
      await _applyMutation(item, sheetsService);
      return true;
    } catch (e) {
      developer.log('Mutation processing failed: $e');
      return false;
    }
  }

  Future<void> _applyMutation(
      Map<String, dynamic> item, GoogleSheetsService sheetsService) async {
    final type = item['type'] as String;
    final payload = jsonDecode(item['payload'] as String);

    switch (type) {
      case 'ADD_BOOKING':
        final booking = BookingModel.fromJson(payload);
        await sheetsService.saveBooking(booking);
        if (booking.rentPayment != null) {
          await sheetsService.addPayment(booking.rentPayment!);
        }
        break;
      case 'CHECK_IN_BOOKING':
        final booking = BookingModel.fromJson(payload['booking'] ?? payload);
        final tenant = payload['tenant'] == null
            ? booking.toTenant()
            : TenantModel.fromJson(payload['tenant']);
        await sheetsService.addTenant(tenant);
        await sheetsService.updateBedStatus(booking.bedId, BedStatus.occupied);
        await sheetsService.saveBooking(booking);
        if (payload['payment'] != null) {
          await sheetsService
              .addPayment(PaymentModel.fromJson(payload['payment']));
        }
        break;
      case 'UPDATE_BOOKING':
        await sheetsService
            .saveBooking(BookingModel.fromJson(payload['booking']));
        if (payload['payment'] != null) {
          await sheetsService
              .addPayment(PaymentModel.fromJson(payload['payment']));
        }
        break;
      case 'CANCEL_BOOKING':
        await sheetsService
            .saveBooking(BookingModel.fromJson(payload['booking']));
        if (payload['expense'] != null) {
          await sheetsService
              .addExpense(ExpenseModel.fromJson(payload['expense']));
        }
        break;
      case 'DELETE_BOOKING':
        await sheetsService.deleteBooking(payload['id']);
        break;
      case 'ADD_BUILDING':
        await sheetsService.addBuilding(BuildingModel.fromJson(payload));
        break;
      case 'UPDATE_BUILDING':
        await sheetsService.updateBuilding(BuildingModel.fromJson(payload));
        break;
      case 'DELETE_BUILDING':
        await sheetsService.deleteBuilding(payload['id']);
        break;
      case 'ADD_ROOM':
        await sheetsService.addRoom(RoomModel.fromJson(payload));
        break;
      case 'UPDATE_ROOM':
        await sheetsService.updateRoom(RoomModel.fromJson(payload));
        break;
      case 'DELETE_ROOM':
        await sheetsService.deleteRoom(payload['id']);
        break;
      case 'ADD_TENANT':
        await sheetsService.addTenant(TenantModel.fromJson(payload));
        break;
      case 'UPDATE_TENANT':
        await sheetsService.updateTenant(TenantModel.fromJson(payload));
        break;
      case 'DELETE_TENANT':
        await sheetsService.deleteTenant(payload['id']);
        break;
      case 'ADD_PAYMENT':
        await sheetsService.addPayment(PaymentModel.fromJson(payload));
        break;
      case 'DELETE_PAYMENT':
        await sheetsService.deletePayment(payload['id']);
        break;
      case 'UPDATE_BED_STATUS':
        await sheetsService.updateBedStatus(
            payload['bedId'],
            BedStatus.values
                .firstWhere((e) => e.toString() == payload['status']));
        break;
      case 'DELETE_BED':
        await sheetsService.deleteBed(payload['id']);
        break;
      case 'ADD_BED':
        await sheetsService.addBed(BedModel.fromJson(payload));
        break;
      case 'ADD_EXPENSE':
        await sheetsService.addExpense(ExpenseModel.fromJson(payload));
        break;
      case 'DELETE_EXPENSE':
        await sheetsService.deleteExpense(payload['id']);
        break;
      default:
        throw UnsupportedError('Unknown mutation type: $type');
    }
  }
}
