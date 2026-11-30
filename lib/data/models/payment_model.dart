/// Payment data model
class PaymentModel {
  final String? paymentId;
  final String tenantId;
  final double amount;
  final String paymentMonth; // Format: YYYY-MM
  final DateTime paidDate;

  /// Rent waived for this month on top of [amount] (no money received).
  final double discount;

  /// What an extra payment was for, e.g. "Parking". Empty for rent.
  final String label;

  PaymentModel({
    this.paymentId,
    required this.tenantId,
    required this.amount,
    required this.paymentMonth,
    required this.paidDate,
    this.discount = 0,
    String label = '',
  }) : label = label.trim();

  /// Money received for something other than rent. It is income, but never
  /// settles rent, so it is left out of every rent balance.
  bool get isExtra => label.isNotEmpty;

  /// How much of the month's rent this payment settles: money plus discount.
  double get settled => isExtra ? 0 : amount + discount;

  PaymentModel copyWith({String? paymentId}) => PaymentModel(
        paymentId: paymentId ?? this.paymentId,
        tenantId: tenantId,
        amount: amount,
        paymentMonth: paymentMonth,
        paidDate: paidDate,
        discount: discount,
        label: label,
      );

  Map<String, dynamic> toJson() {
    return {
      'payment_id': paymentId ?? '',
      'tenant_id': tenantId,
      'amount': amount,
      'payment_month': paymentMonth,
      'paid_date': paidDate.toIso8601String().split('T')[0],
      'discount': discount,
      'label': label,
    };
  }

  factory PaymentModel.fromJson(Map<String, dynamic> json) {
    return PaymentModel(
      paymentId: json['payment_id']?.toString(),
      tenantId: json['tenant_id']?.toString() ?? '',
      amount: double.tryParse(json['amount']?.toString() ?? '0') ?? 0.0,
      paymentMonth: json['payment_month']?.toString() ?? '',
      paidDate: DateTime.tryParse(json['paid_date']?.toString() ?? '') ??
          DateTime.now(),
      discount: _positive(json['discount']),
      label: json['label']?.toString() ?? '',
    );
  }
}

double _positive(Object? value) {
  final parsed = double.tryParse(value?.toString() ?? '') ?? 0;
  return parsed.isFinite && parsed > 0 ? parsed : 0;
}
