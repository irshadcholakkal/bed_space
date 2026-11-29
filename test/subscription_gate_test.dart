import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:bed_space/data/services/subscription_service.dart';
import 'package:bed_space/presentation/screens/subscription_gate.dart';

AccountAccess access(bool allowed, {int remainingSeconds = 20}) =>
    AccountAccess.fromJson({
      'allowed': allowed,
      'suspended': false,
      'server_now': '2026-11-10T12:00:00Z',
      'access_until':
          DateTime.utc(2026, 11, 10, 12, 0, remainingSeconds).toIso8601String(),
      'trial_ends_at': '2026-11-10T12:00:20Z',
      'paid_until': null,
    });

void main() {
  testWidgets(
      'Trial notice hides after five seconds and stays hidden this launch',
      (tester) async {
    Widget workspace() => MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async => access(true, remainingSeconds: 100),
            child: const Scaffold(body: Text('Protected workspace'))));
    await tester.pumpWidget(workspace());
    await tester.pumpAndSettle();
    expect(find.text('Your one-month free trial is active'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Your one-month free trial is active'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Your one-month free trial is active'), findsNothing);
    expect(find.text('Protected workspace'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(workspace());
    await tester.pumpAndSettle();
    expect(find.text('Your one-month free trial is active'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Trial expiry hides workspace; confirmed renewal reopens it',
      (tester) async {
    var status = access(true);
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async => status,
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    status = access(false, remainingSeconds: -1);
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsNothing);
    expect(find.text('Your workspace is paused.'), findsOneWidget);
    status = access(true, remainingSeconds: 100);
    await tester.ensureVisible(find.text('Already paid? Check payment status'));
    await tester.tap(find.text('Already paid? Check payment status'));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('Unavailable server membership fails closed with retry',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async => throw StateError('Unavailable'),
            child: const Text('Protected workspace'))));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets(
      'Missing migration shows a setup reference without opening workspace',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async => throw MembershipCheckFailure.setup,
            child: const Text('Protected workspace'))));
    await tester.pumpAndSettle();
    expect(find.text('Reference: MEMBERSHIP_SETUP'), findsOneWidget);
    expect(
        find.text(
            'Membership verification is not configured yet. Please contact support.'),
        findsOneWidget);
    expect(find.text('Protected workspace'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('stalled membership check offers retry and can reopen workspace',
      (tester) async {
    var stalled = true;
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () => stalled
                ? Completer<AccountAccess>().future
                : Future.value(access(true, remainingSeconds: 100)),
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pump(const Duration(seconds: 21));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Try again'), findsOneWidget);
    stalled = false;
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  AccountAccess savedAccess({bool allowed = true}) => AccountAccess.fromJson({
        'allowed': allowed,
        'suspended': false,
        'server_now': DateTime.now().toUtc().toIso8601String(),
        'access_until': DateTime.now()
            .toUtc()
            .add(const Duration(days: 10))
            .toIso8601String(),
        'trial_ends_at': DateTime.now().toUtc().toIso8601String(),
        'paid_until': null,
      });

  testWidgets(
      'a saved membership opens the workspace before the server answers',
      (tester) async {
    final server = Completer<AccountAccess>();
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadCachedAccess: () async => savedAccess(),
            loadAccess: () => server.future,
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pump();
    expect(find.text('Protected workspace'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    server.complete(savedAccess());
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('an unreachable server keeps a saved membership open',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadCachedAccess: () async => savedAccess(),
            loadAccess: () async => throw MembershipCheckFailure.connection,
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the server can still close a workspace opened from the cache',
      (tester) async {
    for (final answer in <Future<AccountAccess> Function()>[
      () async => savedAccess(allowed: false),
      () async => throw MembershipCheckFailure.session,
    ]) {
      await tester.pumpWidget(MaterialApp(
          home: SubscriptionGate(
              key: UniqueKey(),
              loadCachedAccess: () async => savedAccess(),
              loadAccess: answer,
              child: const Scaffold(body: Text('Protected workspace')))));
      await tester.pumpAndSettle();
      expect(find.text('Protected workspace'), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });
}
