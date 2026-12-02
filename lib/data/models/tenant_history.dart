import 'booking_model.dart';
import 'payment_model.dart';
import 'tenant_model.dart';

/// The stays and bookings that can be attributed to one customer.
class TenantHistory {
  final List<TenantModel> stays;
  final List<BookingModel> bookings;
  final Map<String, TenantModel> records;

  const TenantHistory._(this.stays, this.bookings, this.records);

  factory TenantHistory.forCustomer({
    required TenantModel selected,
    required List<TenantModel> tenants,
    required List<BookingModel> bookings,
  }) {
    final candidates = <String, TenantModel>{
      for (final booking in bookings) booking.bookingId: booking.toTenant(),
      for (final tenant in tenants)
        if (tenant.tenantId case final id?) id: tenant,
      if (selected.tenantId case final id?) id: selected,
    };
    final customerIds =
        candidates.values.map((t) => t.customerId).nonNulls.toSet();
    String? linkedId(TenantModel tenant) =>
        tenant.customerId ??
        (customerIds.contains(tenant.tenantId) ? tenant.tenantId : null);

    final contactOwners = <(String, String), Set<String>>{};
    for (final tenant in candidates.values) {
      final owner = linkedId(tenant);
      final contact = _contact(tenant);
      if (owner != null && contact != null) {
        contactOwners.putIfAbsent(contact, () => {}).add(owner);
      }
    }
    final contact = _contact(selected);
    final owners = contactOwners[contact];
    final customerId =
        linkedId(selected) ?? (owners?.length == 1 ? owners!.single : null);
    final contacts = <(String, String)>{
      if (contact != null) contact,
      for (final tenant in candidates.values)
        if (customerId != null && linkedId(tenant) == customerId)
          if (_contact(tenant) case final contact?) contact,
    };
    bool belongs(TenantModel tenant) {
      if (tenant.tenantId == selected.tenantId) return true;
      final owner = linkedId(tenant);
      if (owner != null) return owner == customerId;
      // Legacy stays without a customer ID can be matched only on contact
      // details that do not belong to multiple known customers.
      final contact = _contact(tenant);
      return contact != null &&
          contacts.contains(contact) &&
          (contactOwners[contact]?.length ?? 0) <= 1;
    }

    final records = Map.of(candidates)..removeWhere((_, t) => !belongs(t));
    return TenantHistory._(
      tenants.where((t) => records.containsKey(t.tenantId)).toList(),
      bookings.where((b) => records.containsKey(b.bookingId)).toList(),
      records,
    );
  }

  static (String, String)? _contact(TenantModel tenant) {
    final name =
        tenant.tenantName.trim().toLowerCase().replaceAll(_spaces, ' ');
    final phone = tenant.phone.replaceAll(_nonDigits, '');
    return name.isEmpty || phone.length < 7 ? null : (name, phone);
  }

  static final _spaces = RegExp(r'\s+');
  static final _nonDigits = RegExp(r'\D');
}

/// One row per customer: a returning customer's earlier stays are folded into
/// their current one (the active stay, or else the most recent). Earlier
/// stays stay on record and still show in the tenant's history.
List<TenantModel> currentStays(Iterable<TenantModel> tenants) {
  final latest = <String, TenantModel>{};
  final unlinked = <TenantModel>[];
  for (final tenant in tenants) {
    final key = tenant.customerKey;
    if (key == null) {
      unlinked.add(tenant);
      continue;
    }
    final kept = latest[key];
    if (kept == null || _isMoreCurrent(tenant, kept)) latest[key] = tenant;
  }
  final keep = {...latest.values, ...unlinked};
  return tenants.where(keep.contains).toList();
}

bool _isMoreCurrent(TenantModel a, TenantModel b) {
  if (a.active != b.active) return a.active;
  return a.joiningDate.isAfter(b.joiningDate);
}

/// A booking's rent may already be present in the Payments data.
Iterable<PaymentModel> paymentsWithBookingRent(
    List<PaymentModel> payments, Iterable<BookingModel> bookings) sync* {
  yield* payments;
  final recorded = payments.map((p) => p.paymentId).toSet();
  for (final booking in bookings) {
    final rent = booking.rentPayment;
    if (rent != null && recorded.add(rent.paymentId)) yield rent;
  }
}
