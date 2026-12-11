import 'package:bed_space/presentation/screens/employee_auth_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final size in const [Size(360, 800), Size(1440, 900)]) {
    testWidgets('team sign-in prefills the invited email at $size',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(
          home: EmployeeAuthScreen(email: 'sam@example.com')));
      await tester.pump();

      expect(find.text('Team sign-in'), findsOneWidget);
      expect(find.text('sam@example.com'), findsOneWidget);
      expect(find.text('Continue with Google'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Create a team account'));
      await tester.tap(find.text('Create a team account'));
      await tester.pump();
      expect(find.text('Create your team account'), findsOneWidget);
      expect(find.text('Your name'), findsOneWidget);

      await tester.ensureVisible(find.text('Sign in').last);
      await tester.tap(find.text('Sign in').last);
      await tester.pump();
      await tester.ensureVisible(find.text('Forgot password?'));
      await tester.tap(find.text('Forgot password?'));
      await tester.pump();
      expect(find.text('Reset your password'), findsOneWidget);
      expect(find.text('Continue with Google'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  test('only employee pages are kept as the destination', () {
    expect(const EmployeeAuthScreen(destination: '/dashboard').home,
        employeeHome);
    expect(
        const EmployeeAuthScreen(
                destination:
                    '/employee-workspaces/00000000-0000-0000-0000-000000000003')
            .home,
        '/employee-workspaces/00000000-0000-0000-0000-000000000003');
  });

  testWidgets('a temporary password must be replaced with a matching new one',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: SetPasswordScreen()));
    expect(find.text('Choose your own password'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'Short1');
    await tester.enterText(find.byType(TextFormField).last, 'Different1');
    await tester.ensureVisible(find.text('Save and continue'));
    await tester.tap(find.text('Save and continue'));
    await tester.pump();
    expect(find.text('Use at least 8 characters'), findsOneWidget);
    expect(find.text('The passwords do not match'), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'Longer-Pass-2026');
    await tester.pump();
    expect(find.text('Strong'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
