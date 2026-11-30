import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/saas_service.dart';
import '../screens/billing_screen.dart' show isStripePage;
import 'error_info.dart';

/// Asks the server for a Stripe Customer Portal link.
Future<String> requestBillingPortalUrl() async {
  final response = await SaasService.client.functions.invoke('stripe-billing',
      body: {'action': 'portal'}).timeout(const Duration(seconds: 30));
  return '${(response.data as Map)['url']}';
}

Future<bool> _openInSameTab(Uri url) => launchUrl(url,
    mode: LaunchMode.externalApplication, webOnlyWindowName: '_self');

/// Opens Stripe's billing page (invoices, card, plan, cancel). Problems are
/// shown as a snackbar. [portalUrl] and [open] are replaceable in tests.
Future<void> openBillingPortal(BuildContext context,
    {Future<String> Function()? portalUrl,
    Future<bool> Function(Uri url)? open}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  try {
    final url = Uri.tryParse(await (portalUrl ?? requestBillingPortalUrl)());
    if (url == null || !isStripePage(url)) {
      throw StateError('Invalid billing link');
    }
    if (!await (open ?? _openInSameTab)(url)) {
      throw StateError('Could not open billing');
    }
  } catch (error) {
    final details = error is FunctionException ? error.details : null;
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
          content: Text(details is Map && details['error'] is String
              ? details['error'] as String
              : error is StateError
                  ? 'Could not open Stripe billing. Please try again.'
                  : friendlyMessage(error))));
  }
}
