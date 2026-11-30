import 'package:supabase_flutter/supabase_flutter.dart';
import 'saas_service.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'offline_status.dart';

class MembershipCheckFailure implements Exception {
  final String reference, message;
  const MembershipCheckFailure(this.reference, this.message);
  static const connection = MembershipCheckFailure('MEMBERSHIP_CONNECTION',
      'We could not verify your membership. Please check your connection and try again.');
  static const setup = MembershipCheckFailure('MEMBERSHIP_SETUP',
      'Membership verification is not configured yet. Please contact support.');
  static const missing = MembershipCheckFailure('MEMBERSHIP_RECORD',
      'Your membership has not been set up yet. Please contact support.');
  static const session = MembershipCheckFailure('MEMBERSHIP_SESSION',
      'Your session has expired. Please sign out and sign in again.');

  static MembershipCheckFailure fromError(Object error) {
    if (error is MembershipCheckFailure) return error;
    if (error is PostgrestException) {
      if (['PGRST202', 'PGRST205', '42P01', '42883', '42501']
          .contains(error.code)) {
        return setup;
      }
      if (['PGRST301', 'PGRST302', 'PGRST303'].contains(error.code)) {
        return session;
      }
    }
    if (error is FormatException || error is TypeError) return setup;
    return connection;
  }
}

class AccountAccess {
  final bool allowed, suspended;
  final DateTime serverNow, accessUntil, trialEndsAt;
  final DateTime? paidUntil;
  final String? billingCycle;

  /// Stripe subscription status (active, trialing, past_due, canceled, …),
  /// or null when the owner never subscribed.
  final String? subscriptionStatus;
  final bool cancelAtPeriodEnd;

  /// True once the owner has a Stripe customer, so the portal can open.
  final bool canManageBilling;

  /// A renewal failed: the workspace stays open until this date while
  /// Stripe retries the card.
  final DateTime? graceUntil;

  /// Open only because of the grace period; paid time has run out.
  final bool inGrace;

  /// Subscribed and Stripe is still collecting payments.
  bool get subscribed => const [
        'active',
        'trialing',
        'past_due',
        'incomplete',
        'unpaid'
      ].contains(subscriptionStatus);

  AccountAccess.fromJson(Map<String, dynamic> json)
      : billingCycle = json['billing_cycle'] as String?,
        subscriptionStatus = json['subscription_status'] as String?,
        cancelAtPeriodEnd = json['cancel_at_period_end'] == true,
        canManageBilling = json['can_manage_billing'] == true,
        graceUntil = json['grace_until'] == null
            ? null
            : DateTime.parse(json['grace_until'] as String),
        inGrace = json['in_grace'] == true,
        allowed = json['allowed'] == true,
        suspended = json['suspended'] == true,
        serverNow = DateTime.parse(json['server_now'] as String),
        accessUntil = DateTime.parse(json['access_until'] as String),
        trialEndsAt = DateTime.parse(json['trial_ends_at'] as String),
        paidUntil = json['paid_until'] == null
            ? null
            : DateTime.parse(json['paid_until'] as String);
}

class SubscriptionService {
  /// The last membership the server confirmed on this device, if it still
  /// grants access by the device clock. Lets the workspace open instantly
  /// while [access] re-checks with the server in the background.
  static Future<AccountAccess?> cachedAccess() async {
    try {
      final user = SaasService.userId;
      if (user == null) return null;
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('bedspace_offline_access_$user');
      if (cached == null) return null;
      final json = jsonDecode(cached) as Map<String, dynamic>;
      final access = AccountAccess.fromJson({
        ...json,
        'server_now': DateTime.now().toUtc().toIso8601String(),
      });
      return access.allowed &&
              !access.suspended &&
              access.accessUntil.isAfter(DateTime.now().toUtc())
          ? access
          : null;
    } catch (_) {
      return null;
    }
  }

  static Future<AccountAccess> access() async {
    try {
      if (SaasService.client.auth.currentSession == null) {
        throw MembershipCheckFailure.session;
      }
      final key = 'bedspace_offline_access_${SaasService.userId}';
      final prefs = await SharedPreferences.getInstance();
      if (await isDeviceOffline()) {
        final cached = prefs.getString(key);
        if (cached == null) throw MembershipCheckFailure.connection;
        final access =
            AccountAccess.fromJson(jsonDecode(cached) as Map<String, dynamic>);
        if (!access.allowed ||
            access.suspended ||
            !access.accessUntil.isAfter(DateTime.now().toUtc())) {
          throw MembershipCheckFailure.connection;
        }
        return AccountAccess.fromJson({
          ...jsonDecode(cached) as Map<String, dynamic>,
          'server_now': DateTime.now().toUtc().toIso8601String(),
        });
      }
      final result = await SaasService.client
          .rpc('account_access')
          .timeout(const Duration(seconds: 15));
      if (result == null) throw MembershipCheckFailure.missing;
      if (result is! Map<String, dynamic>) throw MembershipCheckFailure.setup;
      final access = AccountAccess.fromJson(result);
      await prefs.setString(key, jsonEncode(result));
      return access;
    } catch (error) {
      throw MembershipCheckFailure.fromError(error);
    }
  }
}
