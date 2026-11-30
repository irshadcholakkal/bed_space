import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Where a payment stands, shown as one clear result.
enum PaymentOutcome {
  /// Paid; waiting for Stripe to confirm it to our server.
  processing,

  /// Paid and the membership shows it.
  success,

  /// Paid, but confirmation is taking longer than usual.
  delayed,

  /// The bank wants the owner to approve the payment.
  actionRequired,

  /// The card was declined or the payment did not go through.
  failed,

  /// The owner left checkout; nothing was charged.
  cancelled,
}

/// A button on the result: a label and what it does.
typedef ResultAction = ({String label, VoidCallback? onPressed});

/// A full-width result panel: big icon, title, one or two lines, and actions.
class PaymentResult extends StatelessWidget {
  final PaymentOutcome outcome;
  final String title;
  final String message;

  /// Optional rows such as "Plan · Annual" shown under the message.
  final List<(String, String)> details;
  final ResultAction? primary;
  final ResultAction? secondary;

  const PaymentResult({
    super.key,
    required this.outcome,
    required this.title,
    required this.message,
    this.details = const [],
    this.primary,
    this.secondary,
  });

  (Color, IconData?) get _look => switch (outcome) {
        PaymentOutcome.success => (
            AppTheme.successColor,
            CupertinoIcons.checkmark_alt
          ),
        PaymentOutcome.failed => (AppTheme.errorColor, CupertinoIcons.xmark),
        PaymentOutcome.actionRequired => (
            const Color(0xFFE07B00),
            CupertinoIcons.lock_shield
          ),
        PaymentOutcome.cancelled => (
            AppTheme.secondaryTextColor,
            CupertinoIcons.arrow_uturn_left
          ),
        PaymentOutcome.delayed => (
            const Color(0xFFE07B00),
            CupertinoIcons.clock
          ),
        PaymentOutcome.processing => (AppTheme.secondaryColor, null),
      };

  @override
  Widget build(BuildContext context) {
    final (color, icon) = _look;
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          Center(
            child: Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                  color: color.withValues(alpha: .1), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: icon == null
                  ? SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                          strokeWidth: 3, color: color))
                  : Icon(icon, size: 34, color: color),
            ),
          ),
          const SizedBox(height: 20),
          Text(title,
              key: const ValueKey('payment-result-title'),
              textAlign: TextAlign.center,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textColor)),
          const SizedBox(height: 8),
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                  height: 1.5, color: AppTheme.secondaryTextColor)),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                  color: const Color(0xFFF7F7F7),
                  borderRadius: BorderRadius.circular(12)),
              child: Column(children: [
                for (final (label, value) in details)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(children: [
                      Expanded(
                          child: Text(label,
                              style: const TextStyle(
                                  color: AppTheme.secondaryTextColor))),
                      Flexible(
                        child: Text(value,
                            textAlign: TextAlign.end,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    ]),
                  ),
              ]),
            ),
          ],
          if (primary != null) ...[
            const SizedBox(height: 24),
            FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                onPressed: primary!.onPressed,
                child: Text(primary!.label)),
          ],
          if (secondary != null) ...[
            const SizedBox(height: 8),
            TextButton(
                onPressed: secondary!.onPressed, child: Text(secondary!.label)),
          ],
        ],
      ),
    );
  }
}
