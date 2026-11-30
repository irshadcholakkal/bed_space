import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/saas_service.dart';
import '../../data/services/subscription_service.dart';
import '../screens/billing_screen.dart' show isStripePage;
import '../theme/app_theme.dart';
import 'error_info.dart';

/// One short line about the membership, for Settings.
@visibleForTesting
String membershipSummary(AccountAccess access) {
  String date(DateTime value) =>
      DateFormat('d MMM yyyy').format(value.toLocal());
  final until = date(access.accessUntil);
  final plan = access.billingCycle == 'annual' ? 'Annual' : 'Monthly';
  if (access.suspended) return 'Needs review. Contact support.';
  if (access.subscribed) {
    return switch (access.subscriptionStatus) {
      'past_due' ||
      'unpaid' when access.allowed =>
        'Payment failed. Update your card before $until.',
      'past_due' ||
      'unpaid' =>
        'Payment failed. Workspace paused until your card is updated.',
      'trialing' => '$plan plan · free trial until $until',
      _ when access.cancelAtPeriodEnd =>
        '$plan plan · cancelled, open until $until',
      _ => '$plan plan · renews $until',
    };
  }
  if (!access.allowed) return 'Paused. Subscribe to reopen your workspace.';
  return access.paidUntil != null && access.paidUntil!.isAfter(access.serverNow)
      ? 'Paid until $until'
      : 'Free trial until $until';
}

/// Settings rows for the Bedspace membership: plan and status, and a direct
/// way into Stripe for invoices, card and cancellation.
class MembershipTiles extends StatefulWidget {
  @visibleForTesting
  final Future<AccountAccess> Function()? load;
  @visibleForTesting
  final Future<String> Function()? portalUrl;
  @visibleForTesting
  final Future<bool> Function(Uri url)? open;
  const MembershipTiles({super.key, this.load, this.portalUrl, this.open});

  @override
  State<MembershipTiles> createState() => _MembershipTilesState();
}

class _MembershipTilesState extends State<MembershipTiles> {
  AccountAccess? _access;
  bool _loading = true;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // Show the saved membership straight away, then confirm with the server.
    if (widget.load == null) {
      final cached = await SubscriptionService.cachedAccess();
      if (mounted && cached != null) setState(() => _access = cached);
    }
    try {
      final access = await (widget.load ?? SubscriptionService.access)();
      if (mounted) setState(() => _access = access);
    } catch (_) {
      // Keep whatever was cached; the row explains it cannot check now.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static Future<String> _defaultPortalUrl() async {
    final response = await SaasService.client.functions.invoke('stripe-billing',
        body: {'action': 'portal'}).timeout(const Duration(seconds: 30));
    return '${(response.data as Map)['url']}';
  }

  Future<void> _openPortal() async {
    setState(() => _opening = true);
    try {
      final url = Uri.tryParse(await (widget.portalUrl ?? _defaultPortalUrl)());
      if (url == null || !isStripePage(url)) {
        throw StateError('Invalid billing link');
      }
      final opened = await (widget.open ??
          (url) => launchUrl(url,
              mode: LaunchMode.externalApplication,
              webOnlyWindowName: '_self'))(url);
      if (!opened) throw StateError('Could not open billing');
    } catch (error) {
      if (!mounted) return;
      final details = error is FunctionException ? error.details : null;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(details is Map && details['error'] is String
                ? details['error'] as String
                : error is StateError
                    ? 'Could not open Stripe billing. Please try again.'
                    : friendlyMessage(error))));
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final access = _access;
    final attention = access != null &&
        (access.suspended ||
            !access.allowed ||
            access.subscriptionStatus == 'past_due');
    final canManage = access?.canManageBilling == true;
    return Column(children: [
      ListTile(
        leading: Icon(
            attention
                ? CupertinoIcons.exclamationmark_circle
                : CupertinoIcons.star_circle,
            color: attention ? AppTheme.errorColor : null),
        title: const Text('Subscription'),
        subtitle: Text(
            access != null
                ? membershipSummary(access)
                : _loading
                    ? 'Checking…'
                    : 'Could not check your membership right now.',
            style:
                attention ? const TextStyle(color: AppTheme.errorColor) : null),
        trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
        onTap: () async {
          await context.push('/billing');
          // The plan may have changed there.
          if (mounted) _load();
        },
      ),
      ListTile(
        leading: const Icon(CupertinoIcons.doc_text),
        title: const Text('Billing and invoices'),
        subtitle: Text(canManage
            ? 'Invoices, payment method, change plan or cancel'
            : 'Available after your first subscription'),
        enabled: canManage && !_opening,
        trailing: _opening
            ? const SizedBox.square(
                dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(CupertinoIcons.arrow_up_right_square, size: 16),
        onTap: _openPortal,
      ),
    ]);
  }
}
