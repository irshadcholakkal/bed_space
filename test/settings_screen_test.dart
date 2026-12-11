import 'dart:async';

import 'package:bed_space/data/repositories/management_repository.dart';
import 'package:bed_space/data/repositories/sheet_repository.dart';
import 'package:bed_space/data/services/google_auth_service.dart';
import 'package:bed_space/presentation/blocs/auth/auth_bloc.dart';
import 'package:bed_space/presentation/screens/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _Repository extends Fake implements ManagementRepository {
  int syncs = 0;
  Completer<void> result = Completer<void>();
  @override
  Future<void> triggerSync() {
    syncs++;
    return result.future;
  }
}

class _AuthBloc extends AuthBloc {
  final events = <AuthEvent>[];
  _AuthBloc()
      : super(
            authService: GoogleAuthService(),
            sheetRepository: SheetRepository()) {
    emit(const AuthAuthenticated(
        userEmail: 'owner@example.com', accessToken: 't', sheetId: 'sheet-1'));
  }
  @override
  void add(AuthEvent event) => events.add(event);
}

void main() {
  late _Repository repository;
  late _AuthBloc auth;

  Future<void> open(WidgetTester tester) async {
    repository = _Repository();
    auth = _AuthBloc();
    addTearDown(auth.close);
    await tester.pumpWidget(Provider<ManagementRepository>.value(
        value: repository,
        child: BlocProvider<AuthBloc>.value(
            value: auth, child: const MaterialApp(home: SettingsScreen()))));
  }

  testWidgets('shows the account and only actions that exist', (tester) async {
    await open(tester);
    expect(find.text('owner@example.com'), findsOneWidget);
    expect(find.text('Signed in'), findsOneWidget);
    expect(find.text('Google Sheet'), findsOneWidget);
    expect(find.text('Sync now'), findsOneWidget);
    // Old screen claims that were not true are gone.
    expect(find.textContaining('BedSpace_'), findsNothing);
    expect(find.text('Authenticated via Google'), findsNothing);
  });

  testWidgets('sync now really syncs and only then reports success',
      (tester) async {
    await open(tester);
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    expect(repository.syncs, 1);
    expect(find.text('Up to date with Google Sheets.'), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    // A second tap while syncing does nothing.
    await tester.tap(find.text('Sync now'));
    expect(repository.syncs, 1);
    repository.result.complete();
    await tester.pumpAndSettle();
    expect(find.text('Up to date with Google Sheets.'), findsOneWidget);
  });

  testWidgets('a failed sync does not claim success', (tester) async {
    await open(tester);
    await tester.tap(find.text('Sync now'));
    await tester.pump();
    repository.result.completeError(StateError('offline'));
    await tester.pumpAndSettle();
    expect(find.text('Up to date with Google Sheets.'), findsNothing);
    expect(find.textContaining('Could not refresh'), findsOneWidget);
  });

  testWidgets('sign out asks first, then signs out', (tester) async {
    await open(tester);
    await tester.scrollUntilVisible(find.text('Sign out'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(find.text('Sign out?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(auth.events, isEmpty);
    await tester.scrollUntilVisible(find.text('Sign out'), 200,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Sign out'));
    await tester.pumpAndSettle();
    expect(auth.events.single, isA<AuthSignOutRequested>());
  });

  testWidgets('Settings ends with the Built by credit and contact links',
      (tester) async {
    tester.view.physicalSize = const Size(320, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: BuiltByFooter()))));
    expect(find.text('Built by'), findsOneWidget);
    expect(find.byKey(const ValueKey('built-by-logo')), findsOneWidget);
    expect(find.text('hello@thepercentagecompany.com'), findsOneWidget);
    expect(find.text('+971 56 331 9030'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
