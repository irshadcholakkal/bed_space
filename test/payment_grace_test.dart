import 'package:bed_space/data/services/subscription_service.dart';
import 'package:bed_space/presentation/screens/billing_screen.dart';
import 'package:bed_space/presentation/screens/subscription_gate.dart';
import 'package:bed_space/presentation/widgets/membership_tile.dart';
import 'package:bed_space/presentation/widgets/payment_grace_banner.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.now().toUtc();

/// A renewal failed yesterday; [graceLeft] remains of the 7 days.
AccountAccess pastDue({Duration graceLeft = const Duration(days: 6)}) {
  final paidUntil = _now.subtract(const Duration(days: 1));
  final grace = _now.add(graceLeft);
  final open = grace.isAfter(_now);
  return AccountAccess.fromJson({
    'allowed': open,
    'suspended': false,
    'server_now': _now.toIso8601String(),
    'trial_ends_at': _now.subtract(const Duration(days: 60)).toIso8601String(),
    'paid_until': paidUntil.toIso8601String(),
    'access_until': (open ? grace : paidUntil).toIso8601String(),
    'grace_until': grace.toIso8601String(),
    'in_grace': open,
    'billing_cycle': 'monthly',
    'subscription_status': 'past_due',
    'cancel_at_period_end': false,
    'can_manage_billing': true,
  });
}

void main() {
  testWidgets('during the grace period the workspace stays open with a banner',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async => pastDue(),
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsOneWidget);
    expect(find.byType(PaymentGraceBanner), findsOneWidget);
    expect(
        find.textContaining('Your workspace pauses in 6 days'), findsOneWidget);
    expect(find.text('Update card'), findsOneWidget);
    // Unlike the welcome notice, it does not fade away.
    await tester.pump(const Duration(seconds: 10));
    expect(find.byType(PaymentGraceBanner), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('after the grace period the workspace pauses and explains why',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: SubscriptionGate(
            loadAccess: () async =>
                pastDue(graceLeft: const Duration(hours: -1)),
            child: const Scaffold(body: Text('Protected workspace')))));
    await tester.pumpAndSettle();
    expect(find.text('Protected workspace'), findsNothing);
    expect(find.textContaining('7-day grace period has ended'), findsOneWidget);
    expect(find.textContaining('Your data is safe'), findsOneWidget);
    expect(find.text('Update payment method'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('Update card opens Stripe billing', (tester) async {
    var opened = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: PaymentGraceBanner(
                graceUntil: _now.add(const Duration(hours: 20)),
                now: _now,
                onUpdateCard: (_) async => opened++))));
    expect(find.textContaining('pauses tomorrow'), findsOneWidget);
    await tester.tap(find.text('Update card'));
    await tester.pump();
    expect(opened, 1);
  });

  test('the membership page and Settings describe both stages', () {
    expect(membershipSummary(pastDue()),
        startsWith('Payment failed. Update your card before'));
    expect(membershipSummary(pastDue(graceLeft: const Duration(hours: -1))),
        'Payment failed. Workspace paused until your card is updated.');
  });

  testWidgets('membership page during grace says when it pauses',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: BillingScreen(
            access: pastDue(),
            request: (_) async => {},
            open: (_) async => true)));
    await tester.pump();
    expect(find.textContaining('stays open until'), findsOneWidget);
    expect(find.text('Update payment method'), findsOneWidget);
  });
}
