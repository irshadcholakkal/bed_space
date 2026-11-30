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
import '../widgets/payment_result.dart';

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
    const {'checkout.stripe.com', 'billing.stripe.com', 'invoice.stripe.com'}
        .contains(url.host);

/// Prices shown in the app (Stripe holds the real ones), in dirhams + VAT.
const _monthlyPrice = 50;
const _annualPrice = 540;
const _annualSaving = _monthlyPrice * 12 - _annualPrice;

String _aed(num cents) {
  final value = cents / 100;
  return NumberFormat.currency(
          locale: 'en', symbol: 'AED ', decimalDigits: value % 1 == 0 ? 0 : 2)
      .format(value);
}

/// The result of switching to the annual plan.
typedef _SwitchResult = ({
  PaymentOutcome outcome,
  int paidCents,
  String? url,
  String? error
});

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
  static const _line = Color(0xFFE8E8E8);
  late bool _annual = widget.access?.billingCycle == 'annual';
  bool _busy = false;
  String? _message;
  Timer? _activation;
  int _checks = 0;

  /// The owner closed the checkout result and is back on the overview.
  bool _dismissed = false;
  _SwitchResult? _switch;

  BillingRequest get _request => widget.request ?? _invokeBilling;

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
        widget.access?.subscribed != true) {
      _watch(until: (a) => a?.subscribed == true);
    }
  }

  /// Re-reads the membership every 3 seconds (up to 30 s) until [until].
  void _watch({required bool Function(AccountAccess?) until}) {
    if (_activation?.isActive == true || widget.onRefresh == null) return;
    _checks = 0;
    _activation = Timer.periodic(const Duration(seconds: 3), (timer) {
      if (++_checks > 10 || until(widget.access)) {
        timer.cancel();
        if (mounted) setState(() {});
        return;
      }
      widget.onRefresh!();
    });
  }

  void _stopWatching() {
    _activation?.cancel();
    _activation = null;
  }

  @override
  void didUpdateWidget(BillingScreen old) {
    super.didUpdateWidget(old);
    final access = widget.access;
    final done = _switch != null
        ? access?.billingCycle == 'annual'
        : access?.subscribed == true;
    if (done) _activation?.cancel();
  }

  @override
  void dispose() {
    _activation?.cancel();
    super.dispose();
  }

  String? _errorOf(Object error) {
    if (error is FunctionException) {
      final details = error.details;
      return details is Map && details['error'] is String
          ? details['error'] as String
          : 'Payment is unavailable right now. Please try again later.';
    }
    if (error is StateError) {
      return 'Could not open the payment page. Please try again.';
    }
    return friendlyMessage(error);
  }

  Future<void> _openStripe(Uri? url) async {
    if (url == null || !isStripePage(url)) {
      throw StateError('Invalid payment link');
    }
    if (!await (widget.open ?? _openInSameTab)(url)) {
      throw StateError('Could not open the payment page');
    }
  }

  Future<void> _go(Map<String, dynamic> body) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final data = await _request(body);
      await _openStripe(Uri.tryParse('${data['url']}'));
    } catch (error) {
      if (mounted) setState(() => _message = _errorOf(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _date(DateTime date) =>
      DateFormat('d MMM yyyy').format(date.toLocal());

  bool get _paymentFailed =>
      const ['past_due', 'unpaid'].contains(widget.access?.subscriptionStatus);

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

  /// Short label and colour for the status pill.
  (String, Color) _pill(AccountAccess? access) {
    if (access == null) return ('Unknown', _muted);
    if (access.suspended) return ('Needs review', AppTheme.errorColor);
    if (_paymentFailed) return ('Payment failed', AppTheme.errorColor);
    if (access.subscribed) {
      if (access.cancelAtPeriodEnd) return ('Cancelling', _muted);
      if (access.subscriptionStatus == 'trialing') {
        return ('Free trial', AppTheme.secondaryColor);
      }
      return ('Active', AppTheme.successColor);
    }
    if (access.allowed) {
      return access.paidUntil != null &&
              access.paidUntil!.isAfter(access.serverNow)
          ? ('Paid', AppTheme.successColor)
          : ('Free trial', AppTheme.secondaryColor);
    }
    return ('Paused', AppTheme.errorColor);
  }

  String _planName(AccountAccess? access) {
    if (access?.subscribed != true) {
      if (access == null) return 'Your membership';
      return access.allowed ? 'Free trial' : 'Your workspace is paused.';
    }
    return access!.billingCycle == 'annual' ? 'Annual plan' : 'Monthly plan';
  }

  bool _canUpgrade(AccountAccess? access) =>
      access != null &&
      access.subscribed &&
      access.billingCycle != 'annual' &&
      !access.cancelAtPeriodEnd &&
      !access.suspended &&
      const ['active', 'trialing'].contains(access.subscriptionStatus);

  // ---------------------------------------------------------------- results

  Widget? _result(AccountAccess? access) {
    final subscribed = access?.subscribed == true;
    final switched = _switch;
    if (switched != null) return _switchResult(switched, access);
    if (_dismissed) return null;
    final close = (
      label: 'Back to membership',
      onPressed: () => setState(() => _dismissed = true),
    );
    if (_checkout == 'success') {
      if (subscribed) {
        final annual = access!.billingCycle == 'annual';
        return PaymentResult(
          outcome: PaymentOutcome.success,
          title: 'Payment successful',
          message: 'Thank you. Your membership is active.',
          details: [
            ('Plan', annual ? 'Annual' : 'Monthly'),
            (
              access.subscriptionStatus == 'trialing'
                  ? 'First payment'
                  : 'Next renewal',
              _date(access.accessUntil)
            ),
          ],
          primary: (
            label: 'Go to my workspace',
            onPressed: () => context.go('/dashboard'),
          ),
          secondary: close,
        );
      }
      if (_activation?.isActive == true) {
        return const PaymentResult(
          outcome: PaymentOutcome.processing,
          title: 'Confirming your payment',
          message: 'Payment received. Activating your membership…',
        );
      }
      return PaymentResult(
        outcome: PaymentOutcome.delayed,
        title: 'Payment received',
        message: 'It is taking longer than usual to confirm. This normally '
            'finishes within a minute — you will not be charged twice.',
        primary: (
          label: 'Check again',
          onPressed: widget.onRefresh == null
              ? null
              : () {
                  widget.onRefresh!();
                  _watch(until: (a) => a?.subscribed == true);
                  setState(() {});
                },
        ),
        secondary: close,
      );
    }
    if (_checkout == 'cancelled') {
      return PaymentResult(
        outcome: PaymentOutcome.cancelled,
        title: 'Checkout cancelled',
        message: 'Checkout was cancelled. You have not been charged.',
        primary: (
          label: 'Choose a plan',
          onPressed: () => setState(() => _dismissed = true),
        ),
      );
    }
    return null;
  }

  Widget _switchResult(_SwitchResult result, AccountAccess? access) {
    final close = (
      label: 'Back to membership',
      onPressed: () => setState(() {
            _switch = null;
            _stopWatching();
          }),
    );
    return switch (result.outcome) {
      PaymentOutcome.success => PaymentResult(
          outcome: PaymentOutcome.success,
          title: 'You are on the annual plan',
          message: result.paidCents > 0
              ? 'Payment successful. Your new year starts today.'
              : 'Done. The annual price applies when your free trial ends.',
          details: [
            if (result.paidCents > 0) ('Paid today', _aed(result.paidCents)),
            ('Plan', 'Annual · AED $_annualPrice + VAT'),
            if (access != null && access.billingCycle == 'annual')
              ('Next renewal', _date(access.accessUntil)),
          ],
          primary: close,
        ),
      PaymentOutcome.actionRequired => PaymentResult(
          outcome: PaymentOutcome.actionRequired,
          title: 'Confirm with your bank',
          message: 'Your bank needs you to approve this payment. You stay on '
              'the monthly plan until it is approved.',
          primary: (
            label: 'Approve payment',
            onPressed: () async {
              try {
                await _openStripe(Uri.tryParse('${result.url}'));
              } catch (error) {
                if (mounted) setState(() => _message = _errorOf(error));
              }
            },
          ),
          secondary: close,
        ),
      _ => PaymentResult(
          outcome: PaymentOutcome.failed,
          title: 'Payment failed',
          message: result.error ??
              'The payment did not go through, so you are still on the '
                  'monthly plan. Nothing was charged.',
          primary: (
            label: 'Update payment method',
            onPressed: () => _go({'action': 'portal'}),
          ),
          secondary: close,
        ),
    };
  }

  // ---------------------------------------------------------- annual switch

  Future<void> _confirmSwitch() async {
    final preview = _request({
      'action': 'preview_switch',
      'billing_cycle': 'annual',
    });
    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: FutureBuilder<Map<String, dynamic>>(
            future: preview,
            builder: (context, snapshot) {
              final title = const Text('Switch to annual',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700));
              if (snapshot.hasError) {
                return Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      title,
                      const SizedBox(height: 12),
                      Text(_errorOf(snapshot.error!) ?? '',
                          style: const TextStyle(color: AppTheme.errorColor)),
                      const SizedBox(height: 16),
                      OutlinedButton(
                          onPressed: () => Navigator.pop(sheet, false),
                          child: const Text('Close')),
                    ]);
              }
              if (!snapshot.hasData) {
                return const SizedBox(
                    height: 220,
                    child: Center(child: CircularProgressIndicator()));
              }
              final quote = snapshot.data!;
              final trialing = quote['trialing'] == true;
              final due = (quote['amount_due_cents'] as num?) ?? 0;
              final credit = (quote['credit_cents'] as num?) ?? 0;
              final tax = (quote['tax_cents'] as num?) ?? 0;
              final next = quote['next_charge_at'] == null
                  ? null
                  : DateTime.tryParse('${quote['next_charge_at']}');
              Widget row(String label, String value, {bool bold = false}) =>
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Expanded(
                          child: Text(label,
                              style: TextStyle(
                                  color: bold ? AppTheme.textColor : _muted,
                                  fontWeight: bold ? FontWeight.w600 : null))),
                      Text(value,
                          style: TextStyle(
                              fontWeight:
                                  bold ? FontWeight.w700 : FontWeight.w500,
                              fontSize: bold ? 16 : 14)),
                    ]),
                  );
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  title,
                  const SizedBox(height: 6),
                  Text(
                      'Save AED $_annualSaving a year: AED $_annualPrice instead '
                      'of AED ${_monthlyPrice * 12}.',
                      style: const TextStyle(color: _muted, height: 1.5)),
                  const SizedBox(height: 16),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                        border: Border.all(color: _line),
                        borderRadius: BorderRadius.circular(12)),
                    child: Column(children: [
                      if (trialing) ...[
                        row('Due today', _aed(0), bold: true),
                        if (next != null)
                          row('First annual payment', _date(next)),
                      ] else ...[
                        row('Annual plan', 'AED $_annualPrice'),
                        if (credit > 0)
                          row('Credit for unused days', '− ${_aed(credit)}'),
                        if (tax > 0) row('VAT', _aed(tax)),
                        const Divider(height: 16, color: _line),
                        row('Due today', _aed(due), bold: true),
                        if (next != null) row('Next renewal', _date(next)),
                      ],
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Text(
                      trialing
                          ? 'Nothing is charged now. Your free trial continues.'
                          : 'Your card on file is charged now and your annual '
                              'year starts today. If the payment fails you stay '
                              'on the monthly plan.',
                      style: const TextStyle(
                          color: _muted, fontSize: 13, height: 1.5)),
                  const SizedBox(height: 20),
                  FilledButton(
                      key: const ValueKey('confirm-switch'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 52)),
                      onPressed: () => Navigator.pop(sheet, true),
                      child: Text(trialing
                          ? 'Switch to annual'
                          : 'Pay ${_aed(due)} and switch')),
                  TextButton(
                      onPressed: () => Navigator.pop(sheet, false),
                      child: const Text('Not now')),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (confirmed == true) await _switchPlan();
  }

  Future<void> _switchPlan() async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final data = await _request({
        'action': 'switch_plan',
        'billing_cycle': 'annual',
        'request_id': DateTime.now().millisecondsSinceEpoch.toString(),
      });
      final outcome = switch (data['outcome']) {
        'switched' => PaymentOutcome.success,
        'requires_action' => PaymentOutcome.actionRequired,
        _ => PaymentOutcome.failed,
      };
      if (!mounted) return;
      setState(() => _switch = (
            outcome: outcome,
            paidCents: (data['amount_paid_cents'] as num?)?.toInt() ?? 0,
            url: data['url'] as String?,
            error: data['error'] as String?,
          ));
      if (outcome == PaymentOutcome.success) {
        widget.onRefresh?.call();
        _watch(until: (a) => a?.billingCycle == 'annual');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _switch = (
              outcome: PaymentOutcome.failed,
              paidCents: 0,
              url: null,
              error: _errorOf(error),
            ));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- layout

  @override
  Widget build(BuildContext context) {
    final access = widget.access;
    final result = _result(access);
    return Scaffold(
      backgroundColor: const Color(0xfff5f6f3),
      appBar: AppBar(title: const Text('Membership')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: result != null ? [_card(result)] : _overview(access),
            ),
          ),
        ),
      ),
    );
  }

  Widget _card(Widget child) => Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: _line)),
        child: child,
      );

  List<Widget> _overview(AccountAccess? access) {
    final subscribed = access?.subscribed == true;
    final trialLeft = access != null &&
        !subscribed &&
        access.trialEndsAt.difference(access.serverNow).inHours >= 48;
    final (pillText, pillColor) = _pill(access);
    final manage = subscribed || access?.canManageBilling == true;
    final upgrade = _canUpgrade(access);

    return [
      // Where the membership stands.
      _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
            child: Text(_planName(access),
                style: const TextStyle(
                    fontFamily: 'HedvigLetters', fontSize: 26, height: 1.2)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
                color: pillColor.withValues(alpha: .1),
                borderRadius: BorderRadius.circular(999)),
            child: Text(pillText,
                key: const ValueKey('membership-status'),
                style: TextStyle(
                    color: pillColor,
                    fontWeight: FontWeight.w600,
                    fontSize: 12)),
          ),
        ]),
        if (subscribed) ...[
          const SizedBox(height: 4),
          Text(
              access!.billingCycle == 'annual'
                  ? 'AED $_annualPrice per year + VAT'
                  : 'AED $_monthlyPrice per month + VAT',
              style: const TextStyle(color: _muted)),
        ],
        const SizedBox(height: 12),
        Text(_status(access), style: const TextStyle(height: 1.6)),
        if (_paymentFailed) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: AppTheme.errorColor.withValues(alpha: .06),
                borderRadius: BorderRadius.circular(12)),
            child: const Row(children: [
              Icon(CupertinoIcons.exclamationmark_circle,
                  color: AppTheme.errorColor, size: 20),
              SizedBox(width: 10),
              Expanded(
                  child: Text(
                      'Payment failed. Add a working card and Stripe will '
                      'retry straight away.',
                      style: TextStyle(height: 1.4))),
            ]),
          ),
        ],
        if (manage) ...[
          const SizedBox(height: 20),
          (subscribed && !upgrade ? FilledButton.icon : OutlinedButton.icon)(
              style: subscribed && !upgrade
                  ? FilledButton.styleFrom(minimumSize: const Size(0, 52))
                  : OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: _busy || access?.suspended == true
                  ? null
                  : () => _go({'action': 'portal'}),
              icon: const Icon(CupertinoIcons.creditcard, size: 18),
              label: Text(_paymentFailed
                  ? 'Update payment method'
                  : 'Manage subscription and invoices')),
          if (subscribed)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: Text('Update your card, download invoices or cancel.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: _muted, fontSize: 12)),
            ),
        ],
      ])),

      // Monthly → annual.
      if (upgrade) ...[
        const SizedBox(height: 12),
        _card(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            const Expanded(
              child: Text('Switch to annual',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                  color: AppTheme.secondaryColor.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(999)),
              child: const Text('Save AED $_annualSaving',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.secondaryColor)),
            ),
          ]),
          const SizedBox(height: 6),
          Text(
              access!.subscriptionStatus == 'trialing'
                  ? 'AED $_annualPrice a year instead of AED ${_monthlyPrice * 12}. '
                      'Nothing is charged until your free trial ends.'
                  : 'AED $_annualPrice a year instead of AED ${_monthlyPrice * 12}. '
                      'You only pay the difference today — unused days of '
                      'this month are credited.',
              style: const TextStyle(color: _muted, height: 1.5)),
          const SizedBox(height: 16),
          FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: _busy ? null : _confirmSwitch,
              child: Text(_busy ? 'Switching…' : 'Switch to annual')),
        ])),
      ],

      // Not subscribed: choose a plan.
      if (!subscribed) ...[
        const SizedBox(height: 12),
        _card(Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: _choosePlan(trialLeft, access))),
      ],

      if (_message != null)
        Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Semantics(
                liveRegion: true,
                child: Text(_message!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: AppTheme.errorColor)))),
      if (widget.onRefresh != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: TextButton(
              onPressed: _busy ? null : widget.onRefresh,
              child: const Text('Already paid? Check status')),
        ),
      const SizedBox(height: 4),
      _card(CustomerBillingHistory(access: access)),
      const SizedBox(height: 12),
      const Text(
          'Payments are processed securely by Stripe. Bedspace never sees your card details.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 12, height: 1.6, color: _muted)),
      if (widget.onRefresh != null)
        TextButton(
            onPressed: () => SaasService.client.auth.signOut(),
            child: const Text('Sign out')),
    ];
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
                  color: selected ? AppTheme.primaryColor : _line,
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
            Text(annual ? 'AED $_annualPrice' : 'AED $_monthlyPrice',
                style:
                    const TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
            Text(annual ? 'per year + VAT' : 'per month + VAT',
                style: const TextStyle(color: _muted, fontSize: 12)),
          ]),
        ),
      ),
    );
  }

  List<Widget> _choosePlan(bool trialLeft, AccountAccess? access) => [
        const Text('Choose a plan',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 12),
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
