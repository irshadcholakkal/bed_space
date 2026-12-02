import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../data/models/tenant_model.dart';

final _nonDigits = RegExp(r'\D');

Future<TenantModel?> pickReturningTenant(
    BuildContext context, Iterable<TenantModel> tenants) {
  // Customers already back in a bed are not available to check in again.
  final staying = {
    for (final tenant in tenants)
      if (tenant.active) ...[tenant.customerKey, tenant.tenantId],
  }..remove(null);
  final stays = tenants
      .where((tenant) =>
          !tenant.active &&
          !staying.contains(tenant.customerKey) &&
          !staying.contains(tenant.customerId))
      .toList()
    ..sort((a, b) => (b.checkoutDate ?? b.joiningDate)
        .compareTo(a.checkoutDate ?? a.joiningDate));
  final linkedIds = stays.map((tenant) => tenant.customerId).nonNulls.toSet();
  final seenIds = <String>{};
  final contacts = <(String, String)>{};
  final customers = stays.where((tenant) {
    final id = tenant.customerKey;
    if (id != null && (tenant.customerId != null || linkedIds.contains(id))) {
      return seenIds.add(id);
    }
    final phone = tenant.phone.replaceAll(_nonDigits, '');
    return phone.length < 7 ||
        contacts.add((tenant.tenantName.trim().toLowerCase(), phone));
  }).toList();
  final date = DateFormat('d MMM yyyy');
  var search = '';

  return showDialog<TenantModel>(
    context: context,
    builder: (context) => StatefulBuilder(builder: (context, update) {
      final digits = search.replaceAll(_nonDigits, '');
      final matches = customers.where((tenant) {
        return tenant.tenantName.toLowerCase().contains(search) ||
            (digits.isNotEmpty &&
                tenant.phone.replaceAll(_nonDigits, '').contains(digits));
      }).toList();
      return AlertDialog(
        title: const Text('Saved customers'),
        content: SizedBox(
          width: 420,
          height: 300,
          child: Column(children: [
            TextField(
              onChanged: (value) =>
                  update(() => search = value.trim().toLowerCase()),
              decoration: const InputDecoration(
                labelText: 'Search name or phone',
                prefixIcon: Icon(CupertinoIcons.search),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: matches.isEmpty
                  ? Center(
                      child: Text(customers.isEmpty
                          ? 'No saved customers yet.'
                          : 'No matching customers.'),
                    )
                  : ListView.builder(
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: matches.length,
                      itemBuilder: (context, index) {
                        final tenant = matches[index];
                        final phone = tenant.phone.trim();
                        final checkout = tenant.checkoutDate;
                        final room =
                            tenant.locationHistory.lastOrNull?.roomName;
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(tenant.tenantName),
                          subtitle: Text([
                            if (phone.isNotEmpty) phone,
                            if (checkout == null)
                              'Inactive'
                            else
                              'Checked out ${date.format(checkout)}',
                            if (room != null && room.isNotEmpty) room,
                          ].join(' · ')),
                          onTap: () => Navigator.pop(context, tenant),
                        );
                      },
                    ),
            ),
          ]),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      );
    }),
  );
}
