import 'package:bed_space/data/services/app_update.dart';
import 'package:bed_space/presentation/widgets/app_update_gate.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget _app() => const MaterialApp(
      home: AppUpdateGate(child: Scaffold(body: Text('Workspace'))),
    );

void main() {
  test('parses the web app update state', () {
    final status = AppUpdateStatus.parse('{"state":"available",'
        '"current":{"version":"aaaaaaaaaaaa","app_version":"0.1.0"},'
        '"available":{"version":"bbbbbbbbbbbb","app_version":"0.2.0",'
        '"force":true,"notes":["New tabs", " "]}}');
    expect(status.state, UpdateState.available);
    expect(status.current?.label, '0.1.0 · aaaaaaaa');
    expect(status.available?.notes, ['New tabs']);
    expect(status.mustUpdate, isTrue);
    expect(AppUpdateStatus.parse('not json').state, UpdateState.idle);
  });

  testWidgets('offers an optional update that can be postponed',
      (tester) async {
    await tester.pumpWidget(_app());
    AppUpdate.status.value = AppUpdateStatus.parse(
        '{"state":"available","available":{"version":"v2","notes":["Faster"]}}');
    await tester.pumpAndSettle();
    expect(find.text('A new version is ready'), findsOneWidget);
    expect(find.text('Faster'), findsOneWidget);
    expect(find.text('Update required'), findsNothing);

    await tester.tap(find.text('Later'));
    await tester.pumpAndSettle();
    // The banner slides off screen.
    expect(
        tester.getTopLeft(find.text('A new version is ready')).dy,
        greaterThan(tester.view.physicalSize.height /
            tester.view.devicePixelRatio));
  });

  testWidgets('blocks the app until a required update is installed',
      (tester) async {
    await tester.pumpWidget(_app());
    AppUpdate.status.value = AppUpdateStatus.parse('{"state":"available",'
        '"available":{"version":"v3","app_version":"0.3.0","force":true,'
        '"notes":["Security fix"]}}');
    await tester.pump();
    expect(find.text('Update required'), findsOneWidget);
    expect(find.text('Security fix'), findsOneWidget);
    expect(find.text('Update now'), findsOneWidget);
    expect(find.text('Later'), findsNothing);

    AppUpdate.status.value = AppUpdateStatus.parse('{"state":"updating",'
        '"available":{"version":"v3","force":true}}');
    await tester.pump();
    expect(find.text('Updating…'), findsOneWidget);
    // Stop the spinner so the test can end.
    AppUpdate.status.value = const AppUpdateStatus();
    await tester.pumpAndSettle();
  });
}
