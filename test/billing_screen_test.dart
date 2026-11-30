import 'package:bed_space/data/services/subscription_service.dart';
import 'package:bed_space/presentation/screens/billing_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _now = DateTime.utc(2026, 11, 30);

AccountAccess access({
  bool allowed = true,
  DateTime? trialEnds,
  DateTime? paidUntil,
  String? status,
  String? cycle,
  bool cancelling = false,
  bool customer = false,
}) {
  final trial = trialEnds ?? _now.add(const Duration(days: 20));
  final until = paidUntil ?? trial;
  return AccountAccess.fromJson({
    'allowed': allowed,
    'suspended': false,
    'server_now': _now.toIso8601String(),
    'trial_ends_at': trial.toIso8601String(),
    'access_until': (until.isAfter(trial) ? until : trial).toIso8601String(),
    'paid_until': paidUntil?.toIso8601String(),
    'billing_cycle': cycle,
    'subscription_status': status,
    'cancel_at_period_end': cancelling,
    'can_manage_billing': customer,
  });
}

Future<void> pump(WidgetTester tester, Widget screen) async {
  tester.view.physicalSize = const Size(400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(MaterialApp(home: screen));
  await tester.pump();
}

void main() {
  testWidgets('a trial owner subscribes annually through Stripe Checkout',
      (tester) async {
    final bodies = <Map<String, dynamic>>[];
    Uri? opened;
    await pump(
        tester,
        BillingScreen(
            access: access(),
            request: (body) async {
              bodies.add(body);
              return {'url': 'https://checkout.stripe.com/c/pay/cs_test_1'};
            },
            open: (url) async {
              opened = url;
              return true;
            }));
    expect(find.textContaining('not be charged until your free trial ends'),
        findsOneWidget);
    await tester.tap(find.text('Annual'));
    await tester.pump();
    await tester.tap(find.text('Subscribe annually'));
    await tester.pumpAndSettle();
    expect(bodies.single, {'action': 'checkout', 'billing_cycle': 'annual'});
    expect(opened?.host, 'checkout.stripe.com');
  });

  testWidgets('a subscriber manages the plan in the Stripe portal',
      (tester) async {
    final bodies = <Map<String, dynamic>>[];
    await pump(
        tester,
        BillingScreen(
            access: access(
                paidUntil: _now.add(const Duration(days: 12)),
                status: 'active',
                cycle: 'monthly',
                customer: true),
            request: (body) async {
              bodies.add(body);
              return {'url': 'https://billing.stripe.com/p/session/test_1'};
            },
            open: (_) async => true));
    expect(find.textContaining('Monthly plan. Renews automatically on'),
        findsOneWidget);
    expect(find.textContaining('Subscribe'), findsNothing);
    await tester.tap(find.text('Manage subscription and invoices'));
    await tester.pumpAndSettle();
    expect(bodies.single, {'action': 'portal'});
  });

  testWidgets('a failed renewal asks for a new card', (tester) async {
    await pump(
        tester,
        BillingScreen(
            access: access(
                paidUntil: _now.add(const Duration(days: 2)),
                status: 'past_due',
                customer: true),
            request: (_) async => {},
            open: (_) async => true));
    expect(
        find.textContaining('last payment did not go through'), findsOneWidget);
    expect(find.text('Update payment method'), findsOneWidget);
  });

  testWidgets('a cancelled plan shows when access ends', (tester) async {
    await pump(
        tester,
        BillingScreen(
            access: access(
                paidUntil: DateTime.utc(2027, 1, 5),
                status: 'active',
                cycle: 'annual',
                cancelling: true,
                customer: true),
            request: (_) async => {},
            open: (_) async => true));
    expect(find.textContaining('Annual plan, cancelled'), findsOneWidget);
    expect(find.textContaining('5 Jan 2027'), findsOneWidget);
  });

  testWidgets('returning from Checkout keeps checking until active',
      (tester) async {
    var refreshes = 0;
    await pump(
        tester,
        BillingScreen(
            access: access(allowed: false, trialEnds: _now),
            checkoutResult: 'success',
            onRefresh: () => refreshes++,
            request: (_) async => {},
            open: (_) async => true));
    expect(find.text('Payment received. Activating your membership…'),
        findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    expect(refreshes, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('server and link problems are shown in plain words',
      (tester) async {
    await pump(
        tester,
        BillingScreen(
            access: access(),
            request: (_) async => throw const FunctionException(
                    status: 403,
                    details: {
                      'error': 'Please contact support to review your account.'
                    }),
            open: (_) async => true));
    await tester.tap(find.text('Subscribe monthly'));
    await tester.pumpAndSettle();
    expect(find.text('Please contact support to review your account.'),
        findsOneWidget);
  });

  test('only Stripe-hosted pages are opened', () {
    expect(
        isStripePage(Uri.parse('https://checkout.stripe.com/c/pay/x')), isTrue);
    expect(isStripePage(Uri.parse('https://billing.stripe.com/p/x')), isTrue);
    expect(isStripePage(Uri.parse('https://invoice.stripe.com/i/x')), isTrue);
    expect(isStripePage(Uri.parse('https://evil.example/checkout.stripe.com')),
        isFalse);
    expect(isStripePage(Uri.parse('http://checkout.stripe.com/x')), isFalse);
  });

  AccountAccess monthly({String status = 'active'}) => access(
      paidUntil: _now.add(const Duration(days: 12)),
      status: status,
      cycle: 'monthly',
      customer: true);

  testWidgets('a monthly subscriber previews and switches to annual',
      (tester) async {
    final bodies = <Map<String, dynamic>>[];
    var refreshes = 0;
    await pump(
        tester,
        BillingScreen(
            access: monthly(),
            onRefresh: () => refreshes++,
            request: (body) async {
              bodies.add(body);
              return body['action'] == 'preview_switch'
                  ? {
                      'trialing': false,
                      'amount_due_cents': 51450,
                      'credit_cents': 3000,
                      'tax_cents': 2450,
                      'next_charge_at': '2027-11-30T00:00:00Z',
                    }
                  : {'outcome': 'switched', 'amount_paid_cents': 51450};
            },
            open: (_) async => true));
    expect(find.text('Active'), findsOneWidget);
    expect(find.text('Save AED 60'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Switch to annual'));
    await tester.pumpAndSettle();
    expect(find.text('Credit for unused days'), findsOneWidget);
    expect(find.text('− AED 30'), findsOneWidget);
    expect(find.text('AED 514.50'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('confirm-switch')));
    await tester.pumpAndSettle();
    expect(bodies.map((b) => b['action']), ['preview_switch', 'switch_plan']);
    expect(bodies.last['billing_cycle'], 'annual');
    expect(find.text('You are on the annual plan'), findsOneWidget);
    expect(find.text('Paid today'), findsOneWidget);
    expect(refreshes, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a declined switch shows the failure and keeps monthly',
      (tester) async {
    await pump(
        tester,
        BillingScreen(
            access: monthly(),
            request: (body) async => body['action'] == 'preview_switch'
                ? {'trialing': false, 'amount_due_cents': 51450}
                : {
                    'outcome': 'failed',
                    'error':
                        'Your card was declined, so you are still on the monthly plan.'
                  },
            open: (_) async => true));
    await tester.tap(find.widgetWithText(FilledButton, 'Switch to annual'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-switch')));
    await tester.pumpAndSettle();
    expect(find.text('Payment failed'), findsOneWidget);
    expect(find.textContaining('still on the monthly plan'), findsOneWidget);
    expect(find.text('Update payment method'), findsOneWidget);
    await tester.tap(find.text('Back to membership'));
    await tester.pumpAndSettle();
    expect(find.text('Monthly plan'), findsOneWidget);
  });

  testWidgets('a bank check opens the Stripe invoice page', (tester) async {
    Uri? opened;
    await pump(
        tester,
        BillingScreen(
            access: monthly(),
            request: (body) async => body['action'] == 'preview_switch'
                ? {'trialing': false, 'amount_due_cents': 51450}
                : {
                    'outcome': 'requires_action',
                    'url': 'https://invoice.stripe.com/i/acct_1/test'
                  },
            open: (url) async {
              opened = url;
              return true;
            }));
    await tester.tap(find.widgetWithText(FilledButton, 'Switch to annual'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('confirm-switch')));
    await tester.pumpAndSettle();
    expect(find.text('Confirm with your bank'), findsOneWidget);
    await tester.tap(find.text('Approve payment'));
    await tester.pumpAndSettle();
    expect(opened?.host, 'invoice.stripe.com');
  });

  testWidgets('annual, cancelling and failed plans offer no switch',
      (tester) async {
    for (final a in [
      access(
          status: 'active',
          cycle: 'annual',
          customer: true,
          paidUntil: _now.add(const Duration(days: 100))),
      access(
          status: 'active',
          cycle: 'monthly',
          customer: true,
          cancelling: true,
          paidUntil: _now.add(const Duration(days: 5))),
      access(
          status: 'past_due',
          cycle: 'monthly',
          customer: true,
          paidUntil: _now.add(const Duration(days: 5))),
    ]) {
      await pump(
          tester,
          BillingScreen(
              access: a, request: (_) async => {}, open: (_) async => true));
      expect(find.text('Switch to annual'), findsNothing);
    }
    expect(find.text('Payment failed'), findsOneWidget); // status pill
  });

  testWidgets('payment results: success, then cancelled checkout',
      (tester) async {
    await pump(
        tester,
        BillingScreen(
            access: monthly(),
            checkoutResult: 'success',
            request: (_) async => {},
            open: (_) async => true));
    expect(find.text('Payment successful'), findsOneWidget);
    expect(find.text('Go to my workspace'), findsOneWidget);

    await pump(
        tester,
        BillingScreen(
            key: const ValueKey('cancelled'),
            access: access(),
            checkoutResult: 'cancelled',
            request: (_) async => {},
            open: (_) async => true));
    expect(find.text('Checkout cancelled'), findsOneWidget);
    expect(find.textContaining('You have not been charged'), findsOneWidget);
    await tester.tap(find.text('Choose a plan'));
    await tester.pumpAndSettle();
    expect(find.text('Subscribe monthly'), findsOneWidget);
  });
}
