/// Which employee recorded a payment, booking or tenant change.
///
/// The `workspace-employees` function logs every employee action with the
/// record it touched. The owner's screens use this to show a "by `employee`"
/// chip and to print the collector on receipts. Changes the owner made
/// themselves have no entry.
library;

import 'package:flutter/foundation.dart';

import 'employee_service.dart';
import 'saas_service.dart';

@immutable
class EmployeeMark {
  final String name;
  final String email;
  final String action;
  final DateTime? at;
  const EmployeeMark(
      {required this.name, required this.email, required this.action, this.at});

  /// Short verb for the chip tooltip, e.g. "Collected", "Checked in".
  String get verb =>
      const {
        'collect': 'Collected',
        'void_payment': 'Voided',
        'book': 'Booked',
        'check_in': 'Checked in',
        'check_out': 'Checked out',
        'assign_bed': 'Moved bed',
        'edit_tenant': 'Edited',
        'add_expense': 'Added',
      }[action] ??
      'Changed';
}

class EmployeeAttribution {
  /// Who collected each payment, by payment ID.
  final Map<String, EmployeeMark> payments;

  /// Who made the booking, by booking ID.
  final Map<String, EmployeeMark> bookings;

  /// Every employee change to a tenant, newest first, by tenant ID.
  final Map<String, List<EmployeeMark>> tenants;

  /// Who added each expense, by expense ID.
  final Map<String, EmployeeMark> expenses;

  const EmployeeAttribution._(
      this.payments, this.bookings, this.tenants, this.expenses);
  static const empty = EmployeeAttribution._({}, {}, {}, {});

  /// Builds the lookups from the function's `attribution` reply.
  factory EmployeeAttribution.fromReply(Map<String, dynamic> data) {
    final names = Map<String, dynamic>.from(data['names'] as Map? ?? const {});
    final payments = <String, EmployeeMark>{};
    final bookings = <String, EmployeeMark>{};
    final tenants = <String, List<EmployeeMark>>{};
    final expenses = <String, EmployeeMark>{};
    for (final row in EmployeeService.rows(data, 'activity')) {
      final email = '${row['employee_email'] ?? ''}';
      final action = '${row['action'] ?? ''}';
      final operation = '${row['operation_id'] ?? ''}';
      final details = Map<String, dynamic>.from(row['details'] as Map? ?? {});
      final mark = EmployeeMark(
        name: '${names[email] ?? email}',
        email: email,
        action: action,
        at: DateTime.tryParse('${row['completed_at'] ?? ''}')?.toLocal(),
      );
      void tenant(Object? id) {
        if (id != null && '$id'.isNotEmpty) {
          tenants.putIfAbsent('$id', () => []).add(mark);
        }
      }

      switch (action) {
        case 'collect':
          // The employee's request ID becomes the payment ID in Sheets.
          payments[operation] = mark;
        case 'book':
          bookings[operation] = mark;
        case 'check_in':
          // A checked-in tenant keeps the booking's ID.
          tenant(details['booking']);
        case 'add_expense':
          expenses[operation] = mark;
        case 'check_out' || 'assign_bed' || 'edit_tenant':
          tenant(details['tenant']);
      }
    }
    return EmployeeAttribution._(payments, bookings, tenants, expenses);
  }

  static EmployeeAttribution _cached = empty;
  static DateTime? _loadedAt;
  static Future<EmployeeAttribution>? _loading;

  /// The latest attribution for the signed-in owner. Cached for a minute;
  /// any failure (no employees set up, offline) gives [empty] so screens
  /// never break over a missing chip.
  static Future<EmployeeAttribution> load({bool refresh = false}) {
    if (SaasService.userId == null) return Future.value(empty);
    final fresh = _loadedAt != null &&
        DateTime.now().difference(_loadedAt!) < const Duration(minutes: 1);
    if (!refresh && fresh) return Future.value(_cached);
    return _loading ??= EmployeeService.call('attribution')
        .then((data) {
          _cached = EmployeeAttribution.fromReply(data);
          _loadedAt = DateTime.now();
          return _cached;
        })
        .catchError((_) => _cached)
        .whenComplete(() => _loading = null);
  }
}
