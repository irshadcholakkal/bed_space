import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/saas_service.dart';
import '../../data/services/subscription_service.dart';
import '../theme/app_theme.dart';
import '../widgets/customer_billing_history.dart';
import '../widgets/error_info.dart';

/// Calls the stripe-billing function. Replaceable in tests.
typedef BillingRequest = Future<Map<String, dynamic>> Function(
    Map<String, dynamic> body);

/// Opens a Stripe page. Replaceable in tests.
typedef OpenBillingPage = Future<bool> Function(Uri url);

Future<Map<String, dynamic>> _invokeBilling(Map<String, dynamic> body) async {
  final response = await SaasService.client.functions
      .invoke('stripe-billing', body: body)
      .timeout(const Duration(seconds: 30));
  return Map<String, dynamic>.from(response.data as Map);
}

Future<bool> _openInSameTab(Uri url) => launchUrl(url,
    mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');

/// Only Stripe's own hosted pages are opened.
bool isStripePage(Uri url) =>
    url.scheme == 'https' &&
    (url.host == 'checkout.stripe.com' || url.host == 'billing.stripe.com');

class BillingScreen extends StatefulWidget {
  final AccountAccess? access;
  final VoidCallback? onRefresh;

  /// "success" or "cancelled" after returning from Stripe Checkout. Read
  /// from the address when not given.
  final String? checkoutResult;
  @visibleForTesting
  final BillingRequest? request;
  @visibleForTesting
  final OpenBillingPage? open;

  const BillingScreen(
      {super.key,
      this.access,
      this.onRefresh,
      this.checkoutResult,
      this.request,
      this.open});
  @override
  State<BillingScreen> createState() => _BillingScreenState();
}

class _BillingScreenState extends State<BillingScreen> {
  static const _muted = AppTheme.secondaryTextColor;
  late bool _annual = widget.access?.billingCycle == 'annual';
  bool _busy = false;
  String? _message;
  Timer? _activation;
  int _checks = 0;

  String? get _checkout {
    if (widget.checkoutResult != null) return widget.checkoutResult;
    try {
      return GoRouterState.of(context).uri.queryParameters['checkout'];
    } catch (_) {
      return null;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Back from Checkout: Stripe confirms the payment to our server a few
    // seconds later, so check again until the membership shows up.
    if (_checkout == 'success' &&
        _activation == null &&
        widget.onRefresh != null &&
        widget.access?.subscribed != true) {
      _activation = Timer.periodic(const Duration(seconds: 3), (timer) {
        if (++_checks > 10 || widget.access?.subscribed == true) {
          timer.cancel();
          if (mounted) setState(() {});
          return;
        }
        widget.onRefresh!();
      });
    }
  }

  @override
  void didUpdateWidget(BillingScreen old) {
    super.didUpdateWidget(old);
    if (widget.access?.subscribed == true) _activation?.cancel();
  }

  @override
  void dispose() {
    _activation?.cancel();
    super.dispose();
  }

  Future<void> _go(Map<String, dynamic> body) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final data = await (widget.request ?? _invokeBilling)(body);
      final url = Uri.tryParse('${data['url']}');
      if (url == null || !isStripePage(url)) {
        throw StateError('Invalid payment link');
      }
      if (!await (widget.open ?? _openInSameTab)(url)) {
        throw StateError('Could not open the payment page');
      }
    } on FunctionException catch (error) {
      final details = error.details;
      if (mounted) {
        setState(() => _message = details is Map && details['error'] is String
            ? details['error'] as String
            : 'Payment is unavailable right now. Please try again later.');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _message = error is StateError
            ? 'Could not open the payment page. Please try again.'
            : friendlyMessage(error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _date(DateTime date) =>
      DateFormat('d MMM yyyy').format(date.toLocal());

  /// One sentence about where the membership stands.
  String _status(AccountAccess? access) {
    if (access == null) return 'We could not load your membership.';
    if (access.suspended) {
      return 'Your account needs a review. Please contact support before paying again.';
    }
    final until = _date(access.accessUntil);
    if (access.subscribed) {
      final plan = access.billingCycle == 'annual' ? 'Annual' : 'Monthly';
      return switch (access.subscriptionStatus) {
        'trialing' => '$plan plan. Your free trial runs until $until; '
            'the first payment is taken then.',
        'past_due' ||
        'unpaid' when access.allowed =>
          'Your last payment did not go through. Your workspace stays open '
              'until $until while we retry your card. Update your card to '
              'keep access.',
        'past_due' || 'unpaid' => 'Your payment did not go through and the '
            '7-day grace period has ended, so your workspace is paused. '
            'Update your card to reopen it. Your data is safe in your Google '
            'account.',
        _ when access.cancelAtPeriodEnd =>
          '$plan plan, cancelled. Your workspace stays open until $until.',
        _ => '$plan plan. Renews automatically on $until.',
      };
    }
    if (access.allowed) {
      return access.paidUntil != null &&
              access.paidUntil!.isAfter(access.serverNow)
          ? 'Your workspace is open until $until.'
          : 'Your free trial runs until $until.';
    }
    return 'Your trial or paid period has ended. Subscribe to reopen your '
        'workspace. Your Google files are still in your account.';
  }

  Widget _plan(bool annual) {
    final selected = _annual == annual;
    return Expanded(
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: _busy ? null : () => setState(() => _annual = annual),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
              color: selected
                  ? AppTheme.primaryColor.withValues(alpha: .06)
                  : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: selected
                      ? AppTheme.primaryColor
                      : const Color(0xFFE3E3E3),
                  width: selected ? 2 : 1)),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Wrap(spacing: 6, runSpacing: 4, children: [
              Text(annual ? 'Annual' : 'Monthly',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              if (annual)
                Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                        color: AppTheme.secondaryColor.withValues(alpha: .12),
                        borderRadius: BorderRadius.circular(999)),
                    child: const Text('Save 10%',
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.secondaryColor))),
            ]),
            const SizedBox(height: 8),
            Text(annual ? 'AED 540' : 'AED 50',
                style:
                    const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            Text(annual ? 'per year + VAT' : 'per month + VAT',
                style: const TextStyle(color: _muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final access = widget.access;
    final subscribed = access?.subscribed == true;
    final waiting =
        _checkout == 'success' && !subscribed && _activation?.isActive == true;
    final trialLeft = access != null &&
        !subscribed &&
        access.trialEndsAt.difference(access.serverNow).inHours >= 48;

    return Scaffold(
      backgroundColor: const Color(0xfff5f6f3),
      appBar: AppBar(title: const Text('Your Bedspace membership')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                          access?.allowed == true
                              ? 'Keep your space in sync.'
                              : 'Your workspace is paused.',
                          style: const TextStyle(
                              fontFamily: 'HedvigLetters', fontSize: 30)),
                      const SizedBox(height: 12),
                      Text(_status(access),
                          style: const TextStyle(height: 1.6)),
                      if (waiting || _checkout == 'success') ...[
                        const SizedBox(height: 16),
                        _Notice(
                            icon: subscribed
                                ? CupertinoIcons.checkmark_circle
                                : CupertinoIcons.hourglass,
                            color: AppTheme.secondaryColor,
                            text: subscribed
                                ? 'Thank you. Your membership is active.'
                                : waiting
                                    ? 'Payment received. Activating your membership…'
                                    : 'Payment received. It can take a minute to show here; tap Check status below.'),
                      ] else if (_checkout == 'cancelled') ...[
                        const SizedBox(height: 16),
                        const _Notice(
                            icon: CupertinoIcons.info,
                            color: _muted,
                            text:
                                'Checkout was cancelled. You have not been charged.'),
                      ],
                      const SizedBox(height: 24),
                      if (subscribed || access?.canManageBilling == true) ...[
                        if (!subscribed) ...[
                          ..._choosePlan(trialLeft, access),
                          const SizedBox(height: 12),
                        ],
                        (subscribed ? FilledButton.icon : OutlinedButton.icon)(
                            style: (subscribed
                                ? FilledButton.styleFrom(
                                    minimumSize: const Size(0, 52))
                                : OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 48))),
                            onPressed: _busy || access?.suspended == true
                                ? null
                                : () => _go({'action': 'portal'}),
                            icon:
                                const Icon(CupertinoIcons.creditcard, size: 18),
                            label: Text(const ['past_due', 'unpaid']
                                    .contains(access?.subscriptionStatus)
                                ? 'Update payment method'
                                : 'Manage subscription and invoices')),
                        if (subscribed)
                          const Padding(
                            padding: EdgeInsets.only(top: 8),
                            child: Text(
                                'Change plan, update your card, download invoices or cancel.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: _muted, fontSize: 12)),
                          ),
                      ] else
                        ..._choosePlan(trialLeft, access),
                      if (_message != null)
                        Padding(
                            padding: const EdgeInsets.only(top: 16),
                            child: Semantics(
                                liveRegion: true,
                                child: Text(_message!,
                                    style: const TextStyle(
                                        color: AppTheme.errorColor)))),
                      if (widget.onRefresh != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: TextButton(
                              onPressed: _busy ? null : widget.onRefresh,
                              child: const Text('Already paid? Check status')),
                        ),
                      const SizedBox(height: 8),
                      CustomerBillingHistory(access: access),
                      const SizedBox(height: 8),
                      const Text(
                          'Payments are processed securely by Stripe. Bedspace never sees your card details.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12, height: 1.6, color: _muted)),
                      if (widget.onRefresh != null)
                        TextButton(
                            onPressed: () => SaasService.client.auth.signOut(),
                            child: const Text('Sign out')),
                    ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _choosePlan(bool trialLeft, AccountAccess? access) => [
        Row(children: [_plan(false), const SizedBox(width: 12), _plan(true)]),
        const SizedBox(height: 12),
        Text(
            trialLeft
                ? 'You will not be charged until your free trial ends on '
                    '${_date(access!.trialEndsAt)}. Cancel any time.'
                : 'Renews automatically. Cancel any time. 5% VAT is added '
                    'at checkout.',
            style: const TextStyle(color: _muted, fontSize: 13, height: 1.5)),
        const SizedBox(height: 16),
        FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: _busy || access?.suspended == true
                ? null
                : () => _go({
                      'action': 'checkout',
                      'billing_cycle': _annual ? 'annual' : 'monthly',
                    }),
            child: Text(_busy
                ? 'Opening Stripe…'
                : 'Subscribe ${_annual ? 'annually' : 'monthly'}')),
      ];
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  const _Notice({required this.icon, required this.color, required this.text});
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
            color: color.withValues(alpha: .08),
            borderRadius: BorderRadius.circular(12)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: const TextStyle(height: 1.4))),
        ]),
      );
}
