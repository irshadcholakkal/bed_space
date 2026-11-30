import 'dart:convert';

/// Tenant data model
class TenantModel {
  final String? tenantId;

  /// Shared by each stay created for the same saved customer.
  final String? customerId;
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

  /// Room assignments recorded for this stay in the order they happened.
  final List<TenantLocation> roomHistory;

  TenantModel({
    this.tenantId,
    this.customerId,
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
    this.roomHistory = const [],
  });

  bool get isCheckedOut => !active && checkoutDate != null;

  List<TenantLocation> get locationHistory {
    final locations = [
      ...roomHistory,
      if (roomHistory.lastOrNull?.matches(this) != true)
        TenantLocation(
          buildingId: buildingId,
          roomId: roomId,
          bedId: bedId,
          startedOn: roomHistory.lastOrNull?.startedOn ?? joiningDate,
          datesEstimated: true,
        ),
    ];
    return [
      for (var i = 0; i < locations.length; i++)
        locations[i]._endingOn(i + 1 < locations.length
            ? (locations[i + 1].datesEstimated
                ? null
                : locations[i + 1].startedOn)
            : (isCheckedOut ? checkoutDate : null)),
    ];
  }

  /// Legacy stays serve as their own key when selected for a return.
  String? get customerKey =>
      customerId ?? (tenantId?.isNotEmpty == true ? tenantId : null);

  Map<String, dynamic> toJson() {
    return {
      'tenant_id': tenantId ?? '',
      'customer_id': customerId ?? '',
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
      'room_history': TenantLocation.encode(roomHistory),
    };
  }

  factory TenantModel.fromJson(Map<String, dynamic> json) {
    return TenantModel(
      tenantId: json['tenant_id']?.toString(),
      customerId: parseCustomerId(json['customer_id']),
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
      roomHistory: TenantLocation.decode(json['room_history']),
    );
  }

  TenantModel copyWith({
    String? tenantId,
    String? customerId,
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
    List<TenantLocation>? roomHistory,
  }) {
    return TenantModel(
      tenantId: tenantId ?? this.tenantId,
      customerId: customerId ?? this.customerId,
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
      roomHistory: roomHistory ?? this.roomHistory,
    );
  }

  static String? parseCustomerId(Object? value) {
    final id = value?.toString().trim();
    return id == null || id.isEmpty ? null : id;
  }
}

class TenantLocation {
  final String buildingId;
  final String roomId;
  final String bedId;
  final String? buildingName;
  final String? roomName;
  final String? bedName;
  final DateTime startedOn;
  final DateTime? endedOn;

  /// Older rows might contain the location without its original assignment date.
  final bool datesEstimated;

  const TenantLocation({
    required this.buildingId,
    required this.roomId,
    required this.bedId,
    this.buildingName,
    this.roomName,
    this.bedName,
    required this.startedOn,
    this.endedOn,
    this.datesEstimated = false,
  });

  bool matches(TenantModel tenant) =>
      buildingId == tenant.buildingId &&
      roomId == tenant.roomId &&
      bedId == tenant.bedId;

  TenantLocation _endingOn(DateTime? date) => TenantLocation(
        buildingId: buildingId,
        roomId: roomId,
        bedId: bedId,
        buildingName: buildingName,
        roomName: roomName,
        bedName: bedName,
        startedOn: startedOn,
        endedOn: date != null && !date.isBefore(startedOn) ? date : null,
        datesEstimated: datesEstimated,
      );

  Map<String, dynamic> toJson() => {
        'building_id': buildingId,
        'room_id': roomId,
        'bed_id': bedId,
        if (buildingName != null) 'building_name': buildingName,
        if (roomName != null) 'room_name': roomName,
        if (bedName != null) 'bed_name': bedName,
        'started_on': startedOn.toIso8601String().split('T')[0],
        if (datesEstimated) 'dates_estimated': true,
      };

  static TenantLocation? fromJson(Object? value) {
    if (value is! Map) return null;
    final date = DateTime.tryParse('${value['started_on']}');
    if (date == null) return null;
    return TenantLocation(
      buildingId: value['building_id']?.toString() ?? '',
      roomId: value['room_id']?.toString() ?? '',
      bedId: value['bed_id']?.toString() ?? '',
      buildingName: value['building_name']?.toString(),
      roomName: value['room_name']?.toString(),
      bedName: value['bed_name']?.toString(),
      startedOn: date,
      datesEstimated: value['dates_estimated'] == true,
    );
  }

  static String encode(Iterable<TenantLocation> locations) =>
      jsonEncode([for (final location in locations) location.toJson()]);

  static List<TenantLocation> decode(Object? value) {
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
        if (fromJson(item) case final location?) location,
    ];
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
