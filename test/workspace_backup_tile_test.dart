import 'package:bed_space/presentation/widgets/workspace_backup_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Widget app(BackupRequest request) => MaterialApp(
    home: Scaffold(
        body: ListView(children: [WorkspaceBackupTile(request: request)])));

void main() {
  testWidgets('turning backups on runs the first backup and shows when',
      (tester) async {
    final calls = <String>[];
    final now = DateTime.now().toUtc();
    await tester.pumpWidget(app((action) async {
      calls.add(action);
      return switch (action) {
        'status' => {'enabled': false},
        'enable' => {
            'enabled': true,
            'last_backup_at': now.toIso8601String(),
            'next_backup_at':
                now.add(const Duration(days: 7)).toIso8601String(),
            'last_file_id': 'backup-file',
          },
        _ => throw StateError(action),
      };
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('Off. Turn on'), findsOneWidget);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(calls, ['status', 'enable']);
    expect(find.textContaining('Last backup today at'), findsOneWidget);

    await tester.tap(find.text('Automatic backups'));
    await tester.pumpAndSettle();
    expect(find.text('Back up now'), findsOneWidget);
    expect(find.text('Open Backup spreadsheet'), findsOneWidget);
    expect(find.textContaining('tomorrow'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Back up now reports a problem in plain words', (tester) async {
    final calls = <String>[];
    await tester.pumpWidget(app((action) async {
      calls.add(action);
      return switch (action) {
        'status' => {'enabled': true},
        'backup_now' => {
            'enabled': true,
            'last_error':
                'Google access has expired. Reconnect Google in Settings, then choose Back up now.',
          },
        _ => throw StateError(action),
      };
    }));
    await tester.pumpAndSettle();
    expect(find.text('On. The first backup has not finished yet.'),
        findsOneWidget);
    await tester.tap(find.text('Automatic backups'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Back up now'));
    await tester.pumpAndSettle();
    expect(calls, ['status', 'backup_now']);
    // Shown in the sheet and on the settings row behind it.
    expect(find.textContaining('Google access has expired'), findsNWidgets(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a missing server function is explained, with retry',
      (tester) async {
    var attempts = 0;
    await tester.pumpWidget(app((action) async {
      attempts++;
      throw const FunctionException(status: 404);
    }));
    await tester.pumpAndSettle();
    expect(find.textContaining('not set up on the server yet'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).onChanged, isNull);
    await tester.tap(find.text('Automatic backups'));
    await tester.pumpAndSettle();
    expect(attempts, 2);
  });

  test('a function that was never deployed is named', () {
    for (final error in [
      const FunctionException(status: 404, details: {
        'code': 'NOT_FOUND',
        'message': 'Requested function was not found'
      }),
      const FunctionException(
          status: 0,
          details:
              '{"code":"NOT_FOUND","message":"Requested function was not found"}'),
    ]) {
      expect(backupErrorMessage(error), contains('not set up on the server'));
    }
    expect(backupErrorMessage(const FunctionException(status: 503)),
        contains('error 503'));
  });

  test('server messages are shown as written', () {
    expect(
        backupErrorMessage(const FunctionException(
            status: 409, details: {'error': 'Connect your workspace first.'})),
        'Connect your workspace first.');
  });
}
