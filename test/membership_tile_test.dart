import 'package:bed_space/data/services/subscription_service.dart';
import 'package:bed_space/presentation/widgets/membership_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

final _now = DateTime.utc(2026, 11, 30);

AccountAccess access(
        {String? status,
        bool allowed = true,
        bool cancelling = false,
        bool customer = true,
        DateTime? until}) =>
    AccountAccess.fromJson({
      'allowed': allowed,
      'suspended': false,
      'server_now': _now.toIso8601String(),
      'trial_ends_at':
          _now.subtract(const Duration(days: 40)).toIso8601String(),
      'access_until': (until ?? DateTime.utc(2026, 12, 30)).toIso8601String(),
      'paid_until': (until ?? DateTime.utc(2026, 12, 30)).toIso8601String(),
      'billing_cycle': 'monthly',
      'subscription_status': status,
      'cancel_at_period_end': cancelling,
      'can_manage_billing': customer,
    });

Future<List<String>> pump(WidgetTester tester, AccountAccess value,
    {Future<String> Function()? portal, List<Uri>? opened}) async {
  final visited = <String>[];
  final router = GoRouter(routes: [
    GoRoute(
        path: '/',
        builder: (_, __) => Scaffold(
            body: MembershipTiles(
                load: () async => value,
                portalUrl: portal ??
                    () async => 'https://billing.stripe.com/p/session/test_1',
                open: (url) async {
                  opened?.add(url);
                  return true;
                }))),
    GoRoute(
        path: '/billing',
        builder: (_, __) {
          visited.add('/billing');
          return const Scaffold(body: Text('Membership page'));
        }),
  ]);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pumpAndSettle();
  return visited;
}

void main() {
  test('summary says where the membership stands', () {
    expect(membershipSummary(access(status: 'active')),
        'Monthly plan · renews 30 Dec 2026');
    expect(membershipSummary(access(status: 'active', cancelling: true)),
        'Monthly plan · cancelled, open until 30 Dec 2026');
    expect(membershipSummary(access(status: 'past_due')),
        startsWith('Payment failed'));
    expect(
        membershipSummary(access(
            allowed: false, until: _now.subtract(const Duration(days: 1)))),
        startsWith('Paused'));
  });

  testWidgets('Subscription opens the membership page', (tester) async {
    final visited = await pump(tester, access(status: 'active'));
    expect(find.text('Monthly plan · renews 30 Dec 2026'), findsOneWidget);
    await tester.tap(find.text('Subscription'));
    await tester.pumpAndSettle();
    expect(visited, ['/billing']);
    expect(find.text('Membership page'), findsOneWidget);
  });

  testWidgets('Billing and invoices opens the Stripe portal', (tester) async {
    final opened = <Uri>[];
    await pump(tester, access(status: 'active'), opened: opened);
    await tester.tap(find.text('Billing and invoices'));
    await tester.pumpAndSettle();
    expect(opened.single.host, 'billing.stripe.com');
  });

  testWidgets('billing waits until there is a subscription', (tester) async {
    final opened = <Uri>[];
    await pump(tester, access(customer: false), opened: opened);
    expect(
        find.text('Available after your first subscription'), findsOneWidget);
    await tester.tap(find.text('Billing and invoices'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
  });

  testWidgets('a bad link is refused with a message', (tester) async {
    final opened = <Uri>[];
    await pump(tester, access(status: 'active'),
        portal: () async => 'https://evil.example/portal', opened: opened);
    await tester.tap(find.text('Billing and invoices'));
    await tester.pumpAndSettle();
    expect(opened, isEmpty);
    expect(find.text('Could not open Stripe billing. Please try again.'),
        findsOneWidget);
  });
}
