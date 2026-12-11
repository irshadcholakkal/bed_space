import 'dart:async';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'google_token_store.dart';
import 'saas_service.dart';

const employeePermissions = {
  'occupancy': 'View rooms and occupancy',
  'bookings': 'Manage bookings and occupancy',
  'collect_rent': 'Collect rent',
  'payment_history': 'View payment history',
  'void_payments': 'Void payments',
  'edit_tenants': 'Edit tenant details',
  'expenses': 'Add and view expenses',
};

class EmployeeRequestException implements Exception {
  final String message;
  final int? status;
  const EmployeeRequestException(this.message, {this.status});
  @override
  String toString() => message;
}

class EmployeeService {
  /// Replaces the server in widget tests.
  @visibleForTesting
  static Future<Map<String, dynamic>> Function(
      String action, Map<String, dynamic> fields)? testHandler;

  static Future<Map<String, dynamic>> call(
    String action, [
    Map<String, dynamic> fields = const {},
  ]) async {
    if (testHandler != null) return testHandler!(action, fields);
    try {
      final result = await SaasService.client.functions
          .invoke('workspace-employees', body: {
        ...fields,
        'action': action
      }).timeout(const Duration(seconds: 45));
      return Map<String, dynamic>.from(result.data as Map);
    } on TimeoutException {
      throw const EmployeeRequestException('The connection timed out.',
          status: 0);
    } on FunctionException catch (error) {
      final details = error.details;
      if (error.status == 404 &&
          details is Map &&
          details['code'] == 'NOT_FOUND') {
        throw const EmployeeRequestException(
          'Employee access has not been set up for this app. Ask your administrator to deploy the workspace-employees function.',
          status: 503,
        );
      }
      throw EmployeeRequestException(
        details is Map && details['error'] is String
            ? details['error'] as String
            : 'Employee access is unavailable. Please try again.',
        status: error.status,
      );
    }
  }

  /// The server uses the Google connection it already holds for this owner.
  static Future<void> connect() async {
    final owner = SaasService.userId;
    if (owner == null) {
      throw const EmployeeRequestException(
        'Reconnect Google from Settings, then try again.',
      );
    }
    final pending = await GoogleTokenStore.readPendingRefreshToken(owner);
    await call('connect', {if (pending != null) 'refresh_token': pending});
  }

  static List<Map<String, dynamic>> rows(
          Map<String, dynamic> data, String key) =>
      (data[key] as List? ?? const [])
          .map((item) => Map<String, dynamic>.from(item as Map))
          .toList();
}
