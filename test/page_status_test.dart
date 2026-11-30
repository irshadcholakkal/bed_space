import 'dart:async';

import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/services/google_sheets_service.dart';
import 'package:bed_space/presentation/widgets/error_info.dart';
import 'package:bed_space/presentation/widgets/page_status.dart';
import 'package:bed_space/presentation/widgets/sync_status_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

Widget app(Widget child, {bool reduceMotion = false}) => MaterialApp(
    home: MediaQuery(
        data: MediaQueryData(disableAnimations: reduceMotion),
        child: Scaffold(body: child)));

void main() {
  group('describeError explains failures in plain language', () {
    test('connection and Google problems', () {
      expect(describeError(GoogleConnectionError('x')).kind,
          ErrorKind.googleAccess);
      expect(describeError(SheetsApiException(403, 'x')).kind,
          ErrorKind.googleAccess);
      expect(
          describeError(SheetsApiException(404, 'x')).kind, ErrorKind.notFound);
      final busy = describeError(SheetsApiException(503, 'x'));
      expect(busy.kind, ErrorKind.googleBusy);
      expect(busy.isTransient, isTrue);
      expect(describeError(TimeoutException('slow')).kind, ErrorKind.timeout);
      expect(describeError(http.ClientException('Failed host lookup')).kind,
          ErrorKind.offline);
    });

    test('errors stored as strings by blocs are recognised too', () {
      final sheets = describeError(
          'Exception: Failed to write to sheet: {"error":{"code":500}}');
      expect(sheets.kind, ErrorKind.google);
      expect(sheets.message, isNot(contains('{')));
      expect(describeError('SocketException: Network is unreachable').kind,
          ErrorKind.offline);
    });

    test('the app\'s own rule messages are shown without prefixes', () {
      final info = describeError(
          StateError('Remove the subrooms before deleting this room.'));
      expect(info.kind, ErrorKind.input);
      expect(info.message, 'Remove the subrooms before deleting this room.');
      expect(
          friendlyMessage(
              'Bad state: Remove the subrooms before deleting this room.'),
          'Remove the subrooms before deleting this room.');
    });

    test('technical noise becomes a generic message with details kept', () {
      const raw = "type 'Null' is not a subtype of type 'String' in type cast";
      final info = describeError(raw);
      expect(info.kind, ErrorKind.unknown);
      expect(info.message, isNot(contains('subtype')));
      expect(info.details, raw);
    });
  });

  testWidgets('page error shows what happened, retry and technical details',
      (tester) async {
    var retries = 0;
    await tester.pumpWidget(app(PageError(
        error: SheetsApiException(503, 'Failed to read from sheet: boom'),
        reference: 'REF_1',
        onRetry: () => retries++)));
    expect(find.text('Google Sheets is having trouble'), findsOneWidget);
    expect(find.text('Reference: REF_1'), findsOneWidget);
    expect(find.textContaining('boom'), findsNothing);
    await tester.tap(find.text('Try again'));
    expect(retries, 1);
    await tester.tap(find.text('Technical details'));
    await tester.pump();
    expect(find.textContaining('boom'), findsOneWidget);
  });

  testWidgets('skeletons shimmer, and stay still when motion is reduced',
      (tester) async {
    await tester.pumpWidget(app(const SkeletonList()));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ShaderMask), findsWidgets);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);

    await tester.pumpWidget(app(const SkeletonList(), reduceMotion: true));
    await tester.pump();
    expect(find.byType(ShaderMask), findsNothing);
    expect(find.byType(SkeletonBox), findsWidgets);
  });

  testWidgets('Google access that needs a sign-in offers Reconnect',
      (tester) async {
    final status = ValueNotifier(SyncStatus(
        phase: SyncPhase.failed,
        pending: 1,
        error: GoogleConnectionError('stuck')));
    addTearDown(status.dispose);
    var reconnects = 0, retries = 0;
    await tester.pumpWidget(app(Column(children: [
      SyncStatusBar(
          status: status,
          onRetry: () => retries++,
          onReconnect: () => reconnects++),
    ])));
    expect(find.text('Reconnect'), findsOneWidget);
    await tester.tap(find.text('Reconnect'));
    expect([reconnects, retries], [1, 0]);

    // A passing problem keeps Retry.
    status.value = SyncStatus(
        phase: SyncPhase.failed,
        pending: 1,
        error: GoogleConnectionError('blip', needsReconnect: false));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('sync bar says what background sync is doing', (tester) async {
    final status = ValueNotifier(const SyncStatus());
    addTearDown(status.dispose);
    var retries = 0;
    await tester.pumpWidget(app(Column(children: [
      SyncStatusBar(status: status, onRetry: () => retries++),
    ])));
    // Everything synced: nothing shown.
    expect(find.byType(Text), findsNothing);

    status.value = const SyncStatus(phase: SyncPhase.syncing, pending: 3);
    await tester.pumpAndSettle();
    expect(find.text('Syncing 3 changes to Google Sheets…'), findsOneWidget);

    status.value = const SyncStatus(phase: SyncPhase.offline, pending: 1);
    await tester.pumpAndSettle();
    expect(
        find.textContaining('1 change saved on this device'), findsOneWidget);

    status.value = SyncStatus(
        phase: SyncPhase.failed,
        pending: 2,
        error: GoogleConnectionError('expired'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Sync paused: Reconnect Google'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    expect(retries, 1);

    status.value = const SyncStatus(setAside: 1);
    await tester.pumpAndSettle();
    expect(find.textContaining('could not be saved to Google Sheets'),
        findsOneWidget);
  });
}
