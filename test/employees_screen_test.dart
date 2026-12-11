import 'package:bed_space/data/services/employee_service.dart';
import 'package:bed_space/presentation/screens/employees_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime.now().toUtc();
  Map<String, dynamic> members({bool shared = false}) => {
        'access': 'ready',
        'sheet': {'spreadsheet_id': 'sheet1', 'google_email': 'o@x.com'},
        'names': {'amir@x.com': 'Amir Khan'},
        'members': [
          {
            'id': 1,
            'email': 'amir@x.com',
            'employee_id': 'e1',
            'permissions': ['collect_rent', 'payment_history'],
          },
          {
            'id': 2,
            'email': 'sara.long.email.address@example.com',
            'employee_id': null,
            'permissions': ['occupancy', 'expenses'],
            'account_created': true,
            'temp_password': 'K7PX-29QM',
          },
        ],
        'activity': [
          for (var i = 0; i < 20; i++)
            {
              'employee_email': 'amir@x.com',
              'action': 'collect',
              'completed_at':
                  now.subtract(Duration(hours: i * 2)).toIso8601String(),
              'details': {'amount': 500, 'month': '2026-12'},
            },
        ],
      };

  tearDown(() => EmployeeService.testHandler = null);

  Future<void> pump(WidgetTester tester, {bool shared = false}) async {
    EmployeeService.testHandler = (action, _) async => switch (action) {
          'sheet_privacy' => {
              'files': [
                {
                  'kind': 'spreadsheet',
                  'checked': true,
                  'shared': [
                    if (shared)
                      {'who': 'friend@x.com', 'role': 'writer', 'type': 'user'}
                  ],
                }
              ]
            },
          _ => members(),
        };
    tester.view.physicalSize = const Size(360, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(
                size: Size(360, 1800), textScaler: TextScaler.linear(1.3)),
            child: EmployeesScreen())));
    await tester.pumpAndSettle();
  }

  testWidgets('team overview, compact people and folded setup', (tester) async {
    await pump(tester);
    expect(tester.takeException(), isNull);
    expect(find.text('Active'), findsWidgets);
    expect(find.text('Actions · 7 days'), findsOneWidget);
    // All fine: setup is one line until opened.
    expect(find.text('Workspace ready · spreadsheet private'), findsOneWidget);
    expect(find.text('Employees can open your spreadsheet'), findsNothing);
    await tester.tap(find.text('Details'));
    await tester.pumpAndSettle();
    expect(find.text('Employees can open your spreadsheet'), findsOneWidget);

    // Roles read as text; no permission toggles on the list.
    expect(find.text('Rent collector'), findsOneWidget);
    expect(find.byType(FilterChip), findsNothing);
    expect(find.text('Invitation not accepted yet'), findsOneWidget);
    // The invited employee's temporary password is shown until they change it.
    expect(find.text('K7PX-29QM'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('How your team signs in'), 200,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('How your team signs in'), findsOneWidget);
    expect(find.textContaining('Active '), findsWidgets);

    // Long activity is paged.
    await tester.scrollUntilVisible(find.textContaining('Show more'), 300,
        scrollable: find.byType(Scrollable).first);
    expect(find.text('Show more (5 older)'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('setup problems stay open', (tester) async {
    await pump(tester, shared: true);

    expect(find.text('Workspace setup needs attention'), findsOneWidget);
    expect(find.text('Your spreadsheet is shared in Google'), findsOneWidget);
    expect(find.text('Details'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
