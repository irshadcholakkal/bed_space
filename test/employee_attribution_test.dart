import 'package:bed_space/data/services/employee_attribution.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('maps employee activity to payments, bookings and tenants', () {
    final marks = EmployeeAttribution.fromReply({
      'names': {'sam@example.com': 'Sam'},
      'activity': [
        {
          'operation_id': 'op-collect',
          'employee_email': 'sam@example.com',
          'action': 'collect',
          'details': {'tenant': 't1', 'amount': 500},
          'completed_at': '2026-12-01T10:00:00Z',
        },
        {
          'operation_id': 'op-book',
          'employee_email': 'sam@example.com',
          'action': 'book',
          'details': {'bed': 'b1'},
          'completed_at': '2026-12-01T09:00:00Z',
        },
        {
          'operation_id': 'op-in',
          'employee_email': 'removed@example.com',
          'action': 'check_in',
          'details': {'booking': 'op-book'},
          'completed_at': '2026-12-02T09:00:00Z',
        },
        {
          'operation_id': 'op-out',
          'employee_email': 'sam@example.com',
          'action': 'check_out',
          'details': {'tenant': 't1'},
          'completed_at': '2026-12-03T09:00:00Z',
        },
      ],
    });

    expect(marks.payments['op-collect']?.name, 'Sam');
    expect(marks.payments['op-collect']?.verb, 'Collected');
    expect(marks.bookings['op-book']?.name, 'Sam');
    // A removed employee has no name entry and shows as their email.
    expect(marks.tenants['op-book']?.single.name, 'removed@example.com');
    expect(marks.tenants['t1']?.single.verb, 'Checked out');
    expect(marks.payments['owner-payment'], isNull);
  });
}
