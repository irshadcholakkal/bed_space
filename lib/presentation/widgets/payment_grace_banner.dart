import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/app_theme.dart';
import 'billing_portal.dart';

/// Shown on every page while a failed renewal is in its grace period. It
/// stays until the card is fixed or the grace period ends.
class PaymentGraceBanner extends StatefulWidget {
  final DateTime graceUntil;
  final DateTime now;

  /// Opens Stripe's billing page; replaceable in tests.
  final Future<void> Function(BuildContext context)? onUpdateCard;
  const PaymentGraceBanner(
      {super.key,
      required this.graceUntil,
      required this.now,
      this.onUpdateCard});

  @override
  State<PaymentGraceBanner> createState() => _PaymentGraceBannerState();
}

class _PaymentGraceBannerState extends State<PaymentGraceBanner> {
  bool _opening = false;

  Future<void> _update() async {
    setState(() => _opening = true);
    try {
      await (widget.onUpdateCard ?? openBillingPortal)(context);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final left = widget.graceUntil.difference(widget.now);
    final days = (left.inHours / 24).ceil();
    final when = days <= 0
        ? 'today'
        : days == 1
            ? 'tomorrow'
            : 'in $days days';
    final date = DateFormat('d MMM').format(widget.graceUntil.toLocal());
    return Material(
      color: AppTheme.errorColor.withValues(alpha: .08),
      child: SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
          child: Row(children: [
            const Icon(CupertinoIcons.creditcard,
                size: 18, color: AppTheme.errorColor),
            const SizedBox(width: 10),
            Expanded(
              child: Text.rich(
                TextSpan(children: [
                  const TextSpan(
                      text: 'Payment failed. ',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                  TextSpan(
                      text: 'Your workspace pauses $when ($date) unless your '
                          'card is updated.'),
                ]),
                style: const TextStyle(
                    fontSize: 13, color: AppTheme.textColor, height: 1.35),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.errorColor,
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 12)),
              onPressed: _opening ? null : _update,
              child: Text(_opening ? 'Opening…' : 'Update card'),
            ),
          ]),
        ),
      ),
    );
  }
}
