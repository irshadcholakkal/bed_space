import 'dart:convert';

/// Tenant data model
class TenantModel {
  final String? tenantId;
  final String tenantName;
  final String phone;
  final String buildingId;
  final String roomId;
  final String bedId;
  final double rentAmount;
  final double advanceAmount;
  final DateTime joiningDate;
  final int rentDueDay;
  final bool active;
  final DateTime? checkoutDate;

  /// Taken off the rent every month (prorated with it in part months).
  final double monthlyDiscount;

  /// Regular extra amounts collected each month besides rent, e.g. parking.
  /// They show as upcoming but are never counted as owed.
  final List<MonthlyExtra> monthlyExtras;

  TenantModel({
    this.tenantId,
    required this.tenantName,
    required this.phone,
    required this.buildingId,
    required this.roomId,
    required this.bedId,
    required this.rentAmount,
    required this.advanceAmount,
    required this.joiningDate,
    required this.rentDueDay,
    required this.active,
    this.checkoutDate,
    this.monthlyDiscount = 0,
    this.monthlyExtras = const [],
  });

  Map<String, dynamic> toJson() {
    return {
      'tenant_id': tenantId ?? '',
      'tenant_name': tenantName,
      'phone': phone,
      'building_id': buildingId,
      'room_id': roomId,
      'bed_id': bedId,
      'rent_amount': rentAmount,
      'advance_amount': advanceAmount,
      'joining_date': joiningDate.toIso8601String().split('T')[0],
      'rent_due_day': rentDueDay,
      'active': active ? 'TRUE' : 'FALSE',
      'checkout_date': checkoutDate?.toIso8601String().split('T')[0] ?? '',
      'monthly_discount': monthlyDiscount,
      'monthly_extras': MonthlyExtra.encode(monthlyExtras),
    };
  }

  factory TenantModel.fromJson(Map<String, dynamic> json) {
    return TenantModel(
      tenantId: json['tenant_id']?.toString(),
      tenantName: json['tenant_name']?.toString() ?? '',
      phone: json['phone']?.toString() ?? '',
      buildingId: json['building_id']?.toString() ?? '',
      roomId: json['room_id']?.toString() ?? '',
      bedId: json['bed_id']?.toString() ?? '',
      rentAmount:
          double.tryParse(json['rent_amount']?.toString() ?? '0') ?? 0.0,
      advanceAmount:
          double.tryParse(json['advance_amount']?.toString() ?? '0') ?? 0.0,
      joiningDate: DateTime.tryParse(json['joining_date']?.toString() ?? '') ??
          DateTime.now(),
      rentDueDay: int.tryParse(json['rent_due_day']?.toString() ?? '1') ?? 1,
      active: json['active']?.toString().toUpperCase() == 'TRUE',
      checkoutDate: DateTime.tryParse(json['checkout_date']?.toString() ?? ''),
      monthlyDiscount: () {
        final value =
            double.tryParse(json['monthly_discount']?.toString() ?? '') ?? 0;
        return value.isFinite && value > 0 ? value : 0.0;
      }(),
      monthlyExtras: MonthlyExtra.decode(json['monthly_extras']),
    );
  }

  TenantModel copyWith({
    String? tenantId,
    String? tenantName,
    String? phone,
    String? buildingId,
    String? roomId,
    String? bedId,
    double? rentAmount,
    double? advanceAmount,
    DateTime? joiningDate,
    int? rentDueDay,
    bool? active,
    DateTime? checkoutDate,
    double? monthlyDiscount,
    List<MonthlyExtra>? monthlyExtras,
  }) {
    return TenantModel(
      tenantId: tenantId ?? this.tenantId,
      tenantName: tenantName ?? this.tenantName,
      phone: phone ?? this.phone,
      buildingId: buildingId ?? this.buildingId,
      roomId: roomId ?? this.roomId,
      bedId: bedId ?? this.bedId,
      rentAmount: rentAmount ?? this.rentAmount,
      advanceAmount: advanceAmount ?? this.advanceAmount,
      joiningDate: joiningDate ?? this.joiningDate,
      rentDueDay: rentDueDay ?? this.rentDueDay,
      active: active ?? this.active,
      checkoutDate: checkoutDate ?? this.checkoutDate,
      monthlyDiscount: monthlyDiscount ?? this.monthlyDiscount,
      monthlyExtras: monthlyExtras ?? this.monthlyExtras,
    );
  }
}

/// An amount collected every month besides rent, from [fromMonth] until
/// [untilMonth] (both yyyy-MM, inclusive; no end when [untilMonth] is null).
class MonthlyExtra {
  final String id;
  final String label;
  final double amount;
  final String fromMonth;
  final String? untilMonth;

  MonthlyExtra({
    required this.id,
    required String label,
    required this.amount,
    required this.fromMonth,
    this.untilMonth,
  }) : label = label.trim();

  /// Whether it is collected in [month] (yyyy-MM).
  bool appliesTo(String month) =>
      fromMonth.compareTo(month) <= 0 &&
      (untilMonth == null || month.compareTo(untilMonth!) <= 0);

  MonthlyExtra copyWith(
          {String? label,
          double? amount,
          String? fromMonth,
          String? untilMonth,
          bool clearUntil = false}) =>
      MonthlyExtra(
        id: id,
        label: label ?? this.label,
        amount: amount ?? this.amount,
        fromMonth: fromMonth ?? this.fromMonth,
        untilMonth: clearUntil ? null : untilMonth ?? this.untilMonth,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'label': label,
        'amount': amount,
        'from': fromMonth,
        if (untilMonth != null) 'until': untilMonth,
      };

  static final _month = RegExp(r'^\d{4}-(0[1-9]|1[0-2])$');

  static MonthlyExtra? fromJson(Object? json) {
    if (json is! Map) return null;
    final label = json['label']?.toString().trim() ?? '';
    final amount = double.tryParse(json['amount']?.toString() ?? '') ?? 0;
    final from = json['from']?.toString() ?? '';
    final until = json['until']?.toString();
    if (label.isEmpty || !amount.isFinite || amount <= 0) return null;
    if (!_month.hasMatch(from)) return null;
    return MonthlyExtra(
      id: json['id']?.toString() ?? '$label-$from',
      label: label,
      amount: amount,
      fromMonth: from,
      untilMonth: until != null && _month.hasMatch(until) ? until : null,
    );
  }

  /// Stored in one Sheets cell as JSON; "[]" when there are none.
  static String encode(List<MonthlyExtra> extras) =>
      jsonEncode([for (final e in extras) e.toJson()]);

  /// Reads the stored JSON, skipping anything unreadable.
  static List<MonthlyExtra> decode(Object? value) {
    Object? list = value;
    if (value is String) {
      if (value.trim().isEmpty) return const [];
      try {
        list = jsonDecode(value);
      } on FormatException {
        return const [];
      }
    }
    if (list is! List) return const [];
    return [
      for (final item in list)
        if (MonthlyExtra.fromJson(item) case final extra?) extra,
    ];
  }
}
