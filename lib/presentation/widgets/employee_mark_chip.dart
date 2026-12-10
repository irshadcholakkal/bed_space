import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/services/employee_attribution.dart';
import '../theme/app_theme.dart';

/// A small "by `employee`" chip on a record an employee added or changed.
/// Shows nothing for the owner's own records, or while loading.
class EmployeeMarkChip extends StatelessWidget {
  final EmployeeMark? Function(EmployeeAttribution) _find;
  const EmployeeMarkChip._(this._find, {super.key});

  /// Who collected the payment with [paymentId].
  factory EmployeeMarkChip.payment(String? paymentId, {Key? key}) =>
      EmployeeMarkChip._((a) => a.payments[paymentId], key: key);

  /// Who made the booking with [bookingId].
  factory EmployeeMarkChip.booking(String? bookingId, {Key? key}) =>
      EmployeeMarkChip._((a) => a.bookings[bookingId], key: key);

  /// Who added the expense with [expenseId].
  factory EmployeeMarkChip.expense(String? expenseId, {Key? key}) =>
      EmployeeMarkChip._((a) => a.expenses[expenseId], key: key);

  /// The latest employee change to the tenant with [tenantId], or who booked
  /// them (a tenant checked in from a booking keeps the booking's ID).
  factory EmployeeMarkChip.tenant(String? tenantId, {Key? key}) =>
      EmployeeMarkChip._(
          (a) => a.tenants[tenantId]?.first ?? a.bookings[tenantId],
          key: key);

  @override
  Widget build(BuildContext context) => FutureBuilder<EmployeeAttribution>(
        future: EmployeeAttribution.load(),
        builder: (context, snapshot) {
          final mark = snapshot.data == null ? null : _find(snapshot.data!);
          if (mark == null) return const SizedBox.shrink();
          final when = mark.at == null
              ? ''
              : ' on ${DateFormat('d MMM yyyy, h:mm a').format(mark.at!)}';
          return Tooltip(
            message: '${mark.verb} by ${mark.name} (${mark.email})$when',
            child: Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: AppTheme.primaryColor.withValues(alpha: .08),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.badge_outlined,
                    size: 12, color: AppTheme.primaryColor),
                const SizedBox(width: 4),
                Flexible(
                  child: Text('by ${mark.name}',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.primaryColor)),
                ),
              ]),
            ),
          );
        },
      );
}
