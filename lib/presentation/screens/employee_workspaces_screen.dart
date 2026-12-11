import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show UserAttributes;

import '../../data/services/employee_service.dart';
import '../../data/services/employee_offline_store.dart';
import '../../data/services/offline_status.dart';
import '../../data/services/saas_service.dart';
import '../routing/app_routes.dart';
import '../theme/app_theme.dart';
import '../widgets/page_status.dart';
import '../../data/services/app_currency.dart';

class EmployeeWorkspacesScreen extends StatefulWidget {
  const EmployeeWorkspacesScreen({super.key});

  @override
  State<EmployeeWorkspacesScreen> createState() =>
      _EmployeeWorkspacesScreenState();
}

class _EmployeeWorkspacesScreenState extends State<EmployeeWorkspacesScreen> {
  late Future<Map<String, dynamic>> _workspaces;

  @override
  void initState() {
    super.initState();
    _workspaces = _loadWorkspaces();
    AppSessionRoute.save(SaasService.userId, '/employee-workspaces');
    if (SaasService.passwordRecovery) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _newPassword());
    }
  }

  /// After a password-reset link: choose the new password right away.
  Future<void> _newPassword() async {
    SaasService.passwordRecovery = false;
    final password = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) {
        String? error;
        var saving = false;
        return StatefulBuilder(
          builder: (dialog, update) => AlertDialog(
            icon: const Icon(Icons.lock_reset),
            title: const Text('Choose a new password'),
            content: TextField(
              controller: password,
              obscureText: true,
              autofocus: true,
              autofillHints: const [AutofillHints.newPassword],
              decoration: InputDecoration(
                labelText: 'New password',
                helperText: 'At least 8 characters',
                errorText: error,
                border: const OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(dialog, false),
                child: const Text('Later'),
              ),
              FilledButton(
                onPressed: saving
                    ? null
                    : () async {
                        if (password.text.length < 8) {
                          update(() => error = 'Use at least 8 characters');
                          return;
                        }
                        update(() => saving = true);
                        try {
                          await SaasService.client.auth.updateUser(
                              UserAttributes(password: password.text));
                          if (dialog.mounted) Navigator.pop(dialog, true);
                        } catch (_) {
                          update(() {
                            saving = false;
                            error = 'Could not save the password. Try again.';
                          });
                        }
                      },
                child: Text(saving ? 'Saving…' : 'Save password'),
              ),
            ],
          ),
        );
      },
    );
    password.dispose();
    if (saved == true && mounted) _notice(context, 'Password updated.');
  }

  Future<Map<String, dynamic>> _loadWorkspaces() async {
    final store = EmployeeOfflineStore(SaasService.userId!);
    Map<String, dynamic> data;
    try {
      if (await isDeviceOffline()) {
        throw const EmployeeRequestException('You are offline.', status: 0);
      }
      data = await EmployeeService.call('workspaces');
      if (SaasService.userId != store.account) {
        throw const EmployeeRequestException('Sign in to continue.',
            status: 401);
      }
    } catch (error) {
      if (error is EmployeeRequestException && error.status == 403) {
        try {
          await store.reconcileWorkspaces([]);
          await store.clearSnapshot('list');
        } catch (_) {
          // Show the access error even when browser storage is unavailable.
        }
      }
      if (!EmployeeOfflineStore.canUseCache(error)) rethrow;
      final cached = await store.snapshot('list');
      if (cached == null) rethrow;
      return {...cached, 'offline': true};
    }
    try {
      final active = EmployeeService.rows(data, 'workspaces')
          .where((workspace) => workspace['pending'] != true)
          .toList();
      await store.reconcileWorkspaces(active);
      await store.saveSnapshot('list', {'workspaces': active});
    } catch (_) {
      // The online list remains available with browser storage disabled.
    }
    return data;
  }

  Future<void> _refresh() async {
    final request = _loadWorkspaces();
    setState(() => _workspaces = request);
    try {
      await request;
    } catch (_) {
      // FutureBuilder shows the request error.
    }
  }

  Future<void> _open(Map<String, dynamic> workspace) async {
    if (workspace['pending'] == true) {
      try {
        await EmployeeService.call('accept', {'id': workspace['id']});
      } catch (error) {
        if (mounted) _notice(context, _errorText(error));
        return;
      }
      if (mounted) _refresh();
    }
    if (!mounted) return;
    await context.push('/employee-workspaces/${workspace['id']}',
        extra: workspace['name'] as String?);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Workspaces'),
          actions: [
            TextButton.icon(
              onPressed: () => context.go('/dashboard'),
              icon: const Icon(Icons.home_outlined, size: 18),
              label: const Text('My workspace'),
            ),
            IconButton(
              tooltip: 'Sign out',
              onPressed: () => SaasService.client.auth.signOut(),
              icon: const Icon(Icons.logout),
            ),
          ],
        ),
        body: FutureBuilder<Map<String, dynamic>>(
          future: _workspaces,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const SkeletonList(header: false, items: 3);
            }
            final workspaces =
                EmployeeService.rows(snapshot.data ?? {}, 'workspaces');
            if (snapshot.hasError && workspaces.isEmpty) {
              return PageError(
                  error: _errorText(snapshot.error), onRetry: _refresh);
            }
            final invitations =
                workspaces.where((w) => w['pending'] == true).toList();
            final joined =
                workspaces.where((w) => w['pending'] != true).toList();
            return RefreshIndicator(
              onRefresh: _refresh,
              child: _Centered(
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
                  children: [
                    Text('Where are you working today?',
                        style: Theme.of(context)
                            .textTheme
                            .titleLarge
                            ?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 4),
                    const Text(
                        'Workspaces you have been invited to by property owners.',
                        style: TextStyle(color: AppTheme.secondaryTextColor)),
                    const SizedBox(height: 16),
                    if (snapshot.data?['offline'] == true)
                      const _Banner(
                        icon: Icons.cloud_off_outlined,
                        color: AppTheme.warningColor,
                        text: 'Offline. Showing saved workspaces.',
                      ),
                    if (snapshot.hasError)
                      _Banner(
                        icon: Icons.error_outline,
                        color: AppTheme.errorColor,
                        text: _errorText(snapshot.error),
                      ),
                    if (!snapshot.hasError && workspaces.isEmpty)
                      const _EmptyState(
                        icon: Icons.mark_email_unread_outlined,
                        title: 'No invitations yet',
                        message:
                            'Sign in with the email address your employer invited. '
                            'Pull down to check again.',
                      ),
                    if (invitations.isNotEmpty) ...[
                      const _SectionLabel('Invitations'),
                      for (final workspace in invitations)
                        _WorkspaceCard(
                            workspace: workspace,
                            onOpen: () => _open(workspace)),
                    ],
                    if (joined.isNotEmpty) ...[
                      if (invitations.isNotEmpty)
                        const _SectionLabel('Your workspaces'),
                      for (final workspace in joined)
                        _WorkspaceCard(
                            workspace: workspace,
                            onOpen: () => _open(workspace)),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      );
}

class _WorkspaceCard extends StatelessWidget {
  final Map<String, dynamic> workspace;
  final VoidCallback onOpen;
  const _WorkspaceCard({required this.workspace, required this.onOpen});

  @override
  Widget build(BuildContext context) {
    final pending = workspace['pending'] == true;
    final permissions = (workspace['permissions'] as List? ?? const [])
        .map((key) => employeePermissions[key])
        .whereType<String>()
        .toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _Initials('${workspace['name']}', size: 44),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text('${workspace['name']}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 16, fontWeight: FontWeight.w700)),
                      ),
                      if (pending) ...[
                        const SizedBox(width: 8),
                        const _Tag('New invitation',
                            color: AppTheme.primaryColor),
                      ],
                    ]),
                    const SizedBox(height: 8),
                    Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final permission in permissions)
                        _Tag(permission, color: AppTheme.secondaryColor),
                    ]),
                  ]),
            ),
            const SizedBox(width: 8),
            pending
                ? FilledButton(onPressed: onOpen, child: const Text('Join'))
                : const Icon(Icons.chevron_right,
                    color: AppTheme.secondaryTextColor),
          ]),
        ),
      ),
    );
  }
}

String _errorText(Object? error) => error is EmployeeRequestException
    ? error.message
    : 'Employee access is unavailable. Check your connection and try again.';

void _notice(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

/// Today in the UAE (the workspace's time zone), as YYYY-MM-DD.
String _day() => DateTime.now()
    .toUtc()
    .add(const Duration(hours: 4))
    .toIso8601String()
    .substring(0, 10);

final _dayFormat = DateFormat('d MMM yyyy');
final _monthFormat = DateFormat('MMMM yyyy');

/// "12 Dec 2026" for a YYYY-MM-DD value; the raw text if it does not parse.
String _prettyDay(Object? value) {
  final date = DateTime.tryParse('${value ?? ''}');
  return date == null ? '${value ?? ''}' : _dayFormat.format(date);
}

/// "December 2026" for a YYYY-MM value.
String _prettyMonth(Object? value) {
  final date = DateTime.tryParse('${value ?? ''}-01');
  return date == null ? '${value ?? ''}' : _monthFormat.format(date);
}

/// The currency of the workspace being viewed: the owner's choice, sent
/// with the workspace data (AED until it loads).
String _currency = AppCurrency.fallback;

String _money(Object? value) =>
    AppCurrency.format(num.tryParse('${value ?? ''}') ?? 0,
        currency: _currency);

class EmployeeWorkspaceScreen extends StatefulWidget {
  final String workspaceId;
  final String? initialName;
  const EmployeeWorkspaceScreen(
      {super.key, required this.workspaceId, this.initialName});

  @override
  State<EmployeeWorkspaceScreen> createState() => _EmployeeWorkspaceState();
}

class _EmployeeWorkspaceState extends State<EmployeeWorkspaceScreen> {
  Map<String, dynamic>? _data;
  List<Map<String, dynamic>> _changes = [];
  late final EmployeeOfflineStore _store;
  StreamSubscription<List<ConnectivityResult>>? _connection;
  Timer? _retryTimer;
  String? _error;
  bool _busy = true;
  bool _refreshing = false;
  bool _offline = false;

  String get _workspace => widget.workspaceId;
  String get _name => widget.initialName ?? 'Employee workspace';

  @override
  void initState() {
    super.initState();
    _store = EmployeeOfflineStore(SaasService.userId!);
    AppSessionRoute.save(
        SaasService.userId, '/employee-workspaces/$_workspace');
    _connection = Connectivity().onConnectivityChanged.listen((_) {
      if (mounted && !_busy) unawaited(_refresh());
    }, onError: (Object _) {});
    _retryTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted &&
          !_busy &&
          (_offline ||
              _changes.any((change) => change['state'] == 'pending'))) {
        unawaited(_refresh());
      }
    });
    _refresh();
  }

  @override
  void dispose() {
    _connection?.cancel();
    _retryTimer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    _refreshing = true;
    setState(() {
      _busy = true;
      _error = null;
    });
    Map<String, dynamic>? data;
    var offline = false;
    String? errorText;
    try {
      if (await isDeviceOffline()) {
        throw const EmployeeRequestException('You are offline.', status: 0);
      }
      var latest =
          await EmployeeService.call('data', {'workspace': _workspace});
      if (SaasService.userId != _store.account) {
        throw const EmployeeRequestException('Sign in to continue.',
            status: 401);
      }
      try {
        if (await _store.replay(_workspace,
            isSignedIn: () => SaasService.userId == _store.account,
            send: EmployeeService.call)) {
          latest =
              await EmployeeService.call('data', {'workspace': _workspace});
        }
      } catch (error) {
        if (!EmployeeOfflineStore.canUseCache(error)) rethrow;
        offline = true;
        errorText = _errorText(error);
      }
      if (SaasService.userId != _store.account) {
        throw const EmployeeRequestException('Sign in to continue.',
            status: 401);
      }
      try {
        await _store.saveSnapshot(_workspace, latest);
      } catch (_) {
        errorText = 'Offline storage is unavailable in this browser.';
      }
      data = latest;
    } catch (error) {
      errorText = _errorText(error);
      offline = EmployeeOfflineStore.canUseCache(error);
      data = null;
      try {
        if (offline) {
          data = await _store.snapshot(_workspace);
          if (data == null) {
            errorText = 'Open this workspace online first to use it offline.';
          }
        }
        if (error is EmployeeRequestException &&
            (error.status == 401 || error.status == 403)) {
          await _store.clearSnapshot(_workspace);
          if (error.status == 403) {
            await _store.rejectPending(_workspace, error.message);
          }
        }
      } catch (_) {
        errorText = 'Offline storage is unavailable in this browser.';
      }
    } finally {
      _refreshing = false;
      if (mounted) {
        List<Map<String, dynamic>> changes = [];
        try {
          changes = await _store.changes(_workspace);
        } catch (_) {
          errorText = 'Offline storage is unavailable in this browser.';
        }
        if (mounted && SaasService.userId == _store.account) {
          setState(() {
            _data = data;
            _currency = AppCurrency.isValid(data?['currency'] as String?)
                ? data!['currency'] as String
                : AppCurrency.fallback;
            _busy = false;
            _error = errorText;
            _offline = offline;
            _changes = changes;
          });
        }
      }
    }
  }

  Future<void> _save(String action, Map<String, dynamic> fields) async {
    if (_busy || SaasService.userId != _store.account) return;
    setState(() => _busy = true);
    String id;
    try {
      id = await _store.enqueue(_workspace, action, fields);
    } catch (_) {
      if (mounted) {
        setState(() => _busy = false);
        _notice(context, 'This change could not be saved on this device.');
      }
      return;
    }
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    final matching = _changes.where((change) => change['id'] == id);
    if (matching.isEmpty) {
      if (action != 'collect' && _error == null) {
        _notice(context, 'Saved to Google Sheets.');
      }
    } else if (matching.first['state'] == 'confirmed') {
      await _openReceipt(matching.first);
    } else if (matching.first['state'] == 'pending') {
      _notice(
          context, 'Saved on this device. Waiting to sync to Google Sheets.');
    }
  }

  Future<void> _removeChange(String id) async {
    await _store.removeChange(_workspace, id);
    final updated = await _store.changes(_workspace);
    if (mounted) setState(() => _changes = updated);
  }

  Future<void> _openReceipt(Map<String, dynamic> change) async {
    final acknowledged =
        await _receipt(change, change['fields'] as Map<String, dynamic>);
    if (mounted && acknowledged == true) {
      await _removeChange(change['id'] as String);
    }
  }

  Future<bool?> _receipt(
      Map<String, dynamic> result, Map<String, dynamic> payment) async {
    final tenants = EmployeeService.rows(_data ?? {}, 'tenants');
    final tenant = tenants.where(
      (tenant) => '${tenant['id']}' == '${payment['tenant']}',
    );
    final text = [
      'Rent receipt',
      _name,
      if (tenant.isNotEmpty) '${tenant.first['name']}',
      '${_money(payment['amount'])} for ${payment['month']}',
      'Paid on ${payment['date']}',
      if ('${result['collected_by'] ?? ''}'.isNotEmpty)
        'Collected by ${result['collected_by']}',
      'Payment reference ${result['receipt']}',
    ].join('\n');
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Rent payment recorded'),
        content: SelectableText(text),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) Navigator.pop(context, true);
            },
            child: const Text('Copy receipt'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  Future<void> _collect(Map<String, dynamic> tenant) async {
    final payment = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _CollectRentDialog(
          workspace: _workspace, tenant: tenant, offline: _offline),
    );
    if (payment != null && mounted) await _save('collect', payment);
  }

  Future<void> _form(
    String title,
    String action,
    Map<String, dynamic> base,
    List<_Field> fields, {
    Map<String, String> beds = const {},
    String confirm = 'Save',
    String? message,
  }) async {
    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _FormDialog(
        title: title,
        fields: fields,
        beds: beds,
        confirm: confirm,
        message: message,
      ),
    );
    if (values != null && mounted) await _save(action, {...base, ...values});
  }

  Future<void> _showChanges() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (sheet) => StatefulBuilder(
          builder: (sheet, refresh) => SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(sheet).height * .75),
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                children: [
                  Text('Changes on this device',
                      style: Theme.of(sheet).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  const Text(
                      'Changes sync to Google Sheets automatically when you are online.',
                      style: TextStyle(color: AppTheme.secondaryTextColor)),
                  const SizedBox(height: 8),
                  if (_changes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(child: Text('Everything is synced.')),
                    ),
                  for (final change in _changes)
                    _ChangeTile(
                      change: change,
                      onReceipt: () async {
                        Navigator.pop(sheet);
                        await _openReceipt(change);
                      },
                      onDismiss: () async {
                        await _removeChange(change['id'] as String);
                        refresh(() {});
                      },
                    ),
                ],
              ),
            ),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) {
      return Scaffold(
        appBar: AppBar(title: Text(_name)),
        body: _busy
            ? const SkeletonList(header: false, items: 4)
            : PageError(
                error: _error ?? 'This workspace is unavailable.',
                onRetry: _refresh),
      );
    }
    final permissions =
        (data['permissions'] as List? ?? const []).cast<String>();
    final tenants = EmployeeService.rows(data, 'tenants');
    final rooms = EmployeeService.rows(data, 'rooms');
    final buildings = EmployeeService.rows(data, 'buildings');
    final beds = EmployeeService.rows(data, 'beds');
    final bookings = EmployeeService.rows(data, 'bookings');
    final payments = EmployeeService.rows(data, 'payments');
    final expenses = EmployeeService.rows(data, 'expenses');
    final canBook = permissions.contains('bookings');
    final canCollect = permissions.contains('collect_rent');
    final canVoid = permissions.contains('void_payments');
    final canSeePayments = permissions.contains('payment_history');
    final canSeeOccupancy = canBook || permissions.contains('occupancy');
    final canEditTenants = permissions.contains('edit_tenants');
    final canExpenses = permissions.contains('expenses');
    final showTenants = canSeeOccupancy || canCollect || canEditTenants;

    final view = _WorkspaceView(
      buildings: buildings,
      rooms: rooms,
      beds: beds,
      tenants: tenants,
      reserved: (data['reserved_beds'] as List? ?? const [])
          .map((id) => '$id')
          .toSet(),
    );

    late final List<_TabSpec> tabs;
    tabs = [
      _TabSpec(
          'Today',
          Icons.today_outlined,
          (context) => _overview(context, view, bookings, payments,
              labels: [for (final tab in tabs) tab.label],
              canCollect: canCollect,
              canBook: canBook,
              canSeePayments: canSeePayments,
              canExpenses: canExpenses)),
      if (showTenants)
        _TabSpec(
            'Tenants',
            Icons.people_outline,
            (context) => _TenantsTab(
                  view: view,
                  canCollect: canCollect,
                  canBook: canBook,
                  canEdit: canEditTenants,
                  enabled: _canSave,
                  onCollect: _collect,
                  onEdit: (tenant) => _form('Edit tenant', 'edit_tenant', {
                    'tenant': tenant['id']
                  }, [
                    _Field('name', 'Full name', '${tenant['name'] ?? ''}'),
                    _Field('phone', 'Phone number', '${tenant['phone'] ?? ''}',
                        kind: _FieldKind.phone),
                  ]),
                  onChangeBed: (tenant) => _form('Move ${tenant['name']}',
                      'assign_bed', {'tenant': tenant['id']}, const [],
                      beds: view.vacant, confirm: 'Move tenant'),
                  onCheckOut: (tenant) => _form(
                      'Check out ${tenant['name']}',
                      'check_out',
                      {'tenant': tenant['id']},
                      [
                        _Field('date', 'Check-out date', _day(),
                            kind: _FieldKind.pastDate)
                      ],
                      confirm: 'Check out',
                      message:
                          'The bed becomes free and the tenant moves to past tenants.'),
                )),
      if (canBook)
        _TabSpec(
            'Bookings',
            Icons.event_available_outlined,
            (context) => _BookingsTab(
                  view: view,
                  bookings: bookings,
                  enabled: _canSave,
                  onCheckIn: (booking) => _form('Check in ${booking['name']}',
                      'check_in', {'booking': booking['id']}, const [],
                      confirm: 'Check in',
                      message:
                          '${booking['name']} moves into ${view.bedName(booking['bed'])}.'),
                )),
      if (canSeeOccupancy)
        _TabSpec('Rooms', Icons.bed_outlined,
            (context) => _RoomsTab(view: view, bookings: bookings)),
      if (canSeePayments)
        _TabSpec(
            'Payments',
            Icons.payments_outlined,
            (context) => _PaymentsTab(
                  payments: payments,
                  enabled: _canSave && canVoid,
                  canVoid: canVoid,
                  onVoid: (payment) => _form(
                      'Void ${_money(payment['amount'])} payment',
                      'void_payment',
                      {'payment': payment['id']},
                      const [_Field('reason', 'Reason for voiding', '')],
                      confirm: 'Void payment',
                      message:
                          'The payment is removed from Google Sheets. The owner sees who voided it and why.'),
                )),
      if (canExpenses)
        _TabSpec(
            'Expenses',
            Icons.receipt_long_outlined,
            (context) => _ExpensesTab(
                  expenses: expenses,
                  roomName: view.roomName,
                )),
    ];

    Widget? fab(int index) {
      final name = tabs[index].label;
      if (name == 'Bookings') {
        return FloatingActionButton.extended(
          onPressed:
              !_canSave || view.vacant.isEmpty ? null : () => _newBooking(view),
          icon: const Icon(Icons.add),
          label: const Text('New booking'),
        );
      }
      if (name == 'Expenses') {
        return FloatingActionButton.extended(
          onPressed:
              !_canSave || rooms.isEmpty ? null : () => _addExpense(view, data),
          icon: const Icon(Icons.add),
          label: const Text('Add expense'),
        );
      }
      return null;
    }

    return DefaultTabController(
      key: ValueKey(tabs.map((tab) => tab.label).join('|')),
      length: tabs.length,
      child: Builder(
        builder: (context) {
          final controller = DefaultTabController.of(context);
          return Scaffold(
            appBar: AppBar(
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(_name, overflow: TextOverflow.ellipsis),
                  Text(_syncLabel,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: AppTheme.secondaryTextColor)),
                ],
              ),
              actions: [
                IconButton(
                  onPressed: _showChanges,
                  tooltip: 'Changes on this device',
                  icon: Badge(
                    isLabelVisible: _changes.isNotEmpty,
                    label: Text('${_changes.length}'),
                    child: Icon(_offline
                        ? Icons.cloud_off_outlined
                        : Icons.cloud_done_outlined),
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : _refresh,
                  icon: const Icon(Icons.refresh),
                  tooltip: 'Refresh from Google Sheets',
                ),
                if (!context.canPop())
                  IconButton(
                    onPressed: () => context.go('/employee-workspaces'),
                    icon: const Icon(Icons.swap_horiz),
                    tooltip: 'Switch workspace',
                  ),
              ],
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(50),
                child: Column(children: [
                  TabBar(
                    isScrollable: true,
                    tabAlignment: TabAlignment.start,
                    tabs: [
                      for (final tab in tabs)
                        Tab(
                          height: 46,
                          child: Row(mainAxisSize: MainAxisSize.min, children: [
                            Icon(tab.icon, size: 18),
                            const SizedBox(width: 6),
                            Text(tab.label),
                          ]),
                        ),
                    ],
                  ),
                  SizedBox(
                    height: 2,
                    child: _busy
                        ? const LinearProgressIndicator(minHeight: 2)
                        : null,
                  ),
                ]),
              ),
            ),
            body: Column(children: [
              _syncBanner(),
              Expanded(
                child: TabBarView(
                  children: [
                    for (final tab in tabs)
                      RefreshIndicator(
                        onRefresh: () => _busy ? Future.value() : _refresh(),
                        child: Builder(builder: tab.build),
                      ),
                  ],
                ),
              ),
            ]),
            floatingActionButton: AnimatedBuilder(
              animation: controller,
              builder: (context, _) =>
                  fab(controller.index) ?? const SizedBox.shrink(),
            ),
          );
        },
      ),
    );
  }

  bool get _canSave => !_busy && _data != null;

  int get _pending =>
      _changes.where((change) => change['state'] == 'pending').length;
  int get _rejected =>
      _changes.where((change) => change['state'] == 'rejected').length;

  String get _syncLabel {
    if (_offline) return 'Offline · changes save on this device';
    if (_pending > 0) {
      return 'Syncing $_pending change${_pending == 1 ? '' : 's'}…';
    }
    return 'Synced with Google Sheets';
  }

  Widget _syncBanner() {
    if (_rejected > 0) {
      return _Banner(
        icon: Icons.error_outline,
        color: AppTheme.errorColor,
        text:
            '$_rejected change${_rejected == 1 ? '' : 's'} could not be saved.',
        action: 'Review',
        onAction: _showChanges,
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      );
    }
    final receipts =
        _changes.where((change) => change['state'] == 'confirmed').length;
    if (receipts > 0) {
      return _Banner(
        icon: Icons.receipt_outlined,
        color: AppTheme.successColor,
        text:
            '$receipts payment${receipts == 1 ? '' : 's'} synced. Receipt ready.',
        action: 'View',
        onAction: _showChanges,
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      );
    }
    if (_offline) {
      return _Banner(
        icon: Icons.cloud_off_outlined,
        color: AppTheme.warningColor,
        text: _pending > 0
            ? 'Offline. $_pending change${_pending == 1 ? '' : 's'} will sync when you reconnect.'
            : 'Offline. Showing saved data.',
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      );
    }
    if (_error != null) {
      return _Banner(
        icon: Icons.error_outline,
        color: AppTheme.errorColor,
        text: _error!,
        action: 'Retry',
        onAction: _busy ? null : _refresh,
        margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      );
    }
    return const SizedBox.shrink();
  }

  Future<void> _newBooking(_WorkspaceView view) => _form(
        'New booking',
        'book',
        {},
        [
          const _Field('name', 'Tenant name', ''),
          const _Field('phone', 'Phone number', '', kind: _FieldKind.phone),
          _Field('date', 'Move-in date', _day(), kind: _FieldKind.date),
        ],
        beds: view.vacant,
        confirm: 'Create booking',
      );

  Future<void> _addExpense(
      _WorkspaceView view, Map<String, dynamic> data) async {
    final expense = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (_) => _ExpenseDialog(
        rooms: view.roomNames,
        types:
            (data['expense_types'] as List? ?? const ['OTHER']).cast<String>(),
      ),
    );
    if (expense != null && mounted) await _save('add_expense', expense);
  }

  Widget _overview(
    BuildContext context,
    _WorkspaceView view,
    List<Map<String, dynamic>> bookings,
    List<Map<String, dynamic>> payments, {
    required List<String> labels,
    required bool canCollect,
    required bool canBook,
    required bool canSeePayments,
    required bool canExpenses,
  }) {
    final today = _day();
    final month = today.substring(0, 7);
    final dueCheckIns = bookings
        .where((booking) => '${booking['date']}'.compareTo(today) <= 0)
        .toList();
    final thisMonth = payments.where((payment) =>
        '${payment['date']}'.startsWith(month) &&
        '${payment['label'] ?? ''}'.trim().isEmpty);
    final collected = thisMonth.fold<num>(
        0, (sum, payment) => sum + (num.tryParse('${payment['amount']}') ?? 0));
    void go(String tab) {
      final index = labels.indexOf(tab);
      if (index >= 0) DefaultTabController.of(context).animateTo(index);
    }

    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Text(_dayFormat.format(DateTime.parse(today)),
              style: const TextStyle(color: AppTheme.secondaryTextColor)),
          const SizedBox(height: 2),
          Text('Today at $_name',
              style: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 16),
          LayoutBuilder(builder: (context, size) {
            final stats = [
              if (labels.contains('Tenants'))
                _Stat(Icons.people_outline, '${view.tenants.length}',
                    'Active tenants', AppTheme.secondaryColor),
              if (view.beds.isNotEmpty)
                _Stat(Icons.bed_outlined, '${view.vacant.length}', 'Free beds',
                    AppTheme.successColor),
              if (canBook)
                _Stat(Icons.login, '${dueCheckIns.length}', 'Check-ins due',
                    AppTheme.warningColor),
              if (canSeePayments)
                _Stat(Icons.payments_outlined, _money(collected),
                    'Rent collected this month', AppTheme.primaryColor),
            ];
            final columns = size.maxWidth > 640 ? 4 : 2;
            final width = (size.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(spacing: 12, runSpacing: 12, children: [
              for (final stat in stats) SizedBox(width: width, child: stat),
            ]);
          }),
          const SizedBox(height: 24),
          if (canCollect || canBook || canExpenses) ...[
            const _SectionLabel('Quick actions'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (canCollect)
                FilledButton.icon(
                  onPressed: () => go('Tenants'),
                  icon: const Icon(Icons.payments_outlined, size: 18),
                  label: const Text('Collect rent'),
                ),
              if (canBook)
                FilledButton.tonalIcon(
                  onPressed: !_canSave || view.vacant.isEmpty
                      ? null
                      : () => _newBooking(view),
                  icon: const Icon(Icons.event_available_outlined, size: 18),
                  label: const Text('New booking'),
                ),
              if (canExpenses)
                FilledButton.tonalIcon(
                  onPressed: !_canSave || view.rooms.isEmpty
                      ? null
                      : () => _addExpense(view, _data!),
                  icon: const Icon(Icons.receipt_long_outlined, size: 18),
                  label: const Text('Add expense'),
                ),
            ]),
            const SizedBox(height: 24),
          ],
          if (canBook) ...[
            const _SectionLabel('Check-ins due'),
            if (dueCheckIns.isEmpty)
              const _Muted('No one is due to move in today.'),
            for (final booking in dueCheckIns)
              _BookingCard(
                booking: booking,
                bed: view.bedName(booking['bed']),
                enabled: _canSave,
                onCheckIn: () => _form('Check in ${booking['name']}',
                    'check_in', {'booking': booking['id']}, const [],
                    confirm: 'Check in',
                    message:
                        '${booking['name']} moves into ${view.bedName(booking['bed'])}.'),
              ),
            const SizedBox(height: 24),
          ],
          if (canSeePayments && thisMonth.isNotEmpty) ...[
            const _SectionLabel('Latest payments'),
            for (final payment in thisMonth.toList().reversed.take(5))
              _PaymentTile(payment: payment),
          ],
        ],
      ),
    );
  }
}

/// The workspace's rooms and beds, with readable names for each.
class _WorkspaceView {
  final List<Map<String, dynamic>> buildings, rooms, beds, tenants;
  final Set<String> reserved;
  late final Map<String, String> roomNames;
  late final Map<String, String> _bedNames;
  late final Map<String, Map<String, dynamic>> tenantByBed;

  _WorkspaceView({
    required this.buildings,
    required this.rooms,
    required this.beds,
    required this.tenants,
    required this.reserved,
  }) {
    final buildingNames = {
      for (final building in buildings) '${building['id']}': building['name'],
    };
    roomNames = {
      for (final room in rooms)
        '${room['id']}':
            '${buildingNames['${room['building']}'] ?? 'Building'} · Room ${room['name']}',
    };
    _bedNames = {};
    for (final bed in beds) {
      final type =
          '${bed['type']}'.toUpperCase() == 'UPPER' ? 'Upper' : 'Lower';
      final same = beds
          .where((other) =>
              other['room'] == bed['room'] &&
              '${other['type']}'.toUpperCase() ==
                  '${bed['type']}'.toUpperCase())
          .toList();
      final number = same.length > 1 ? ' ${same.indexOf(bed) + 1}' : '';
      _bedNames['${bed['id']}'] =
          '${roomNames['${bed['room']}'] ?? 'Room'} · $type bed$number';
    }
    tenantByBed = {
      for (final tenant in tenants)
        if (tenant['bed'] != null) '${tenant['bed']}': tenant,
    };
  }

  String roomName(Object? id) => roomNames['$id'] ?? 'Room';
  String bedName(Object? id) => _bedNames['$id'] ?? 'Bed not assigned';

  /// Free beds that no booking holds, by ID, for the bed pickers.
  Map<String, String> get vacant => {
        for (final bed in beds)
          if ('${bed['status']}'.toUpperCase() == 'VACANT' &&
              !reserved.contains('${bed['id']}'))
            '${bed['id']}': bedName(bed['id']),
      };
}

class _TabSpec {
  final String label;
  final IconData icon;
  final WidgetBuilder build;
  const _TabSpec(this.label, this.icon, this.build);
}

enum _FieldKind { text, phone, date, pastDate }

class _Field {
  final String key, label, initial;
  final _FieldKind kind;
  const _Field(this.key, this.label, this.initial,
      {this.kind = _FieldKind.text});
}

// ---------------------------------------------------------------------------
// Tabs

class _TenantsTab extends StatefulWidget {
  final _WorkspaceView view;
  final bool canCollect, canBook, canEdit, enabled;
  final void Function(Map<String, dynamic>) onCollect,
      onEdit,
      onChangeBed,
      onCheckOut;
  const _TenantsTab({
    required this.view,
    required this.canCollect,
    required this.canBook,
    required this.canEdit,
    required this.enabled,
    required this.onCollect,
    required this.onEdit,
    required this.onChangeBed,
    required this.onCheckOut,
  });

  @override
  State<_TenantsTab> createState() => _TenantsTabState();
}

class _TenantsTabState extends State<_TenantsTab>
    with AutomaticKeepAliveClientMixin {
  String _query = '';

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final query = _query.toLowerCase();
    final tenants = widget.view.tenants
        .where((tenant) =>
            query.isEmpty ||
            '${tenant['name']}'.toLowerCase().contains(query) ||
            '${tenant['phone'] ?? ''}'.contains(query) ||
            widget.view.bedName(tenant['bed']).toLowerCase().contains(query))
        .toList()
      ..sort((a, b) =>
          '${a['name']}'.toLowerCase().compareTo('${b['name']}'.toLowerCase()));
    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          _SearchField(
            hint: 'Search by name, phone or room',
            onChanged: (value) => setState(() => _query = value.trim()),
          ),
          const SizedBox(height: 12),
          _Muted(
              '${tenants.length} active tenant${tenants.length == 1 ? '' : 's'}'),
          const SizedBox(height: 8),
          if (tenants.isEmpty)
            _EmptyState(
              icon: Icons.people_outline,
              title: _query.isEmpty ? 'No active tenants' : 'No matches',
              message: _query.isEmpty
                  ? 'Checked-in tenants appear here.'
                  : 'Try a different name, phone number or room.',
            ),
          for (final tenant in tenants)
            Card(
              margin: const EdgeInsets.only(bottom: 10),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                child: Row(children: [
                  _Initials('${tenant['name']}'),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${tenant['name']}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 15)),
                        if (tenant['bed'] != null)
                          Text(widget.view.bedName(tenant['bed']),
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: AppTheme.secondaryTextColor,
                                  fontSize: 13)),
                        if ('${tenant['phone'] ?? ''}'.isNotEmpty)
                          Text('${tenant['phone']}',
                              style: const TextStyle(
                                  color: AppTheme.secondaryTextColor,
                                  fontSize: 13)),
                      ],
                    ),
                  ),
                  if (widget.canCollect)
                    FilledButton.tonal(
                      onPressed: widget.enabled
                          ? () => widget.onCollect(tenant)
                          : null,
                      child: const Text('Collect'),
                    ),
                  if (widget.canEdit || widget.canBook)
                    PopupMenuButton<String>(
                      enabled: widget.enabled,
                      tooltip: 'More actions',
                      onSelected: (action) => switch (action) {
                        'edit' => widget.onEdit(tenant),
                        'move' => widget.onChangeBed(tenant),
                        _ => widget.onCheckOut(tenant),
                      },
                      itemBuilder: (_) => [
                        if (widget.canEdit)
                          const PopupMenuItem(
                            value: 'edit',
                            child: ListTile(
                                leading: Icon(Icons.edit_outlined),
                                title: Text('Edit details')),
                          ),
                        if (widget.canBook)
                          PopupMenuItem(
                            value: 'move',
                            enabled: widget.view.vacant.isNotEmpty,
                            child: const ListTile(
                                leading: Icon(Icons.swap_horiz),
                                title: Text('Change bed')),
                          ),
                        if (widget.canBook)
                          const PopupMenuItem(
                            value: 'out',
                            child: ListTile(
                                leading: Icon(Icons.logout),
                                title: Text('Check out')),
                          ),
                      ],
                    ),
                ]),
              ),
            ),
        ],
      ),
    );
  }
}

class _BookingsTab extends StatelessWidget {
  final _WorkspaceView view;
  final List<Map<String, dynamic>> bookings;
  final bool enabled;
  final void Function(Map<String, dynamic>) onCheckIn;
  const _BookingsTab({
    required this.view,
    required this.bookings,
    required this.enabled,
    required this.onCheckIn,
  });

  @override
  Widget build(BuildContext context) {
    final sorted = [...bookings]
      ..sort((a, b) => '${a['date']}'.compareTo('${b['date']}'));
    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          _Muted(
              '${sorted.length} upcoming booking${sorted.length == 1 ? '' : 's'} · '
              '${view.vacant.length} free bed${view.vacant.length == 1 ? '' : 's'}'),
          const SizedBox(height: 8),
          if (sorted.isEmpty)
            const _EmptyState(
              icon: Icons.event_available_outlined,
              title: 'No upcoming bookings',
              message: 'Reserve a free bed with New booking.',
            ),
          for (final booking in sorted)
            _BookingCard(
              booking: booking,
              bed: view.bedName(booking['bed']),
              enabled: enabled,
              onCheckIn: () => onCheckIn(booking),
            ),
        ],
      ),
    );
  }
}

class _BookingCard extends StatelessWidget {
  final Map<String, dynamic> booking;
  final String bed;
  final bool enabled;
  final VoidCallback onCheckIn;
  const _BookingCard({
    required this.booking,
    required this.bed,
    required this.enabled,
    required this.onCheckIn,
  });

  @override
  Widget build(BuildContext context) {
    final today = DateTime.parse(_day());
    final date = DateTime.tryParse('${booking['date']}');
    final days = date == null ? 0 : date.difference(today).inDays;
    final due = days <= 0;
    final (label, color) = switch (days) {
      < 0 => ('${-days} day${days == -1 ? '' : 's'} late', AppTheme.errorColor),
      0 => ('Moving in today', AppTheme.warningColor),
      1 => ('Tomorrow', AppTheme.secondaryColor),
      _ => ('In $days days', AppTheme.secondaryColor),
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(children: [
          _Initials('${booking['name']}'),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${booking['name']}',
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w600, fontSize: 15)),
                Text(bed,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppTheme.secondaryTextColor, fontSize: 13)),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 4, children: [
                  _Tag(_prettyDay(booking['date']),
                      color: AppTheme.secondaryTextColor),
                  _Tag(label, color: color),
                ]),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: due ? '' : 'Check-in opens on the move-in date',
            child: FilledButton(
              onPressed: enabled && due ? onCheckIn : null,
              child: const Text('Check in'),
            ),
          ),
        ]),
      ),
    );
  }
}

class _RoomsTab extends StatelessWidget {
  final _WorkspaceView view;
  final List<Map<String, dynamic>> bookings;
  const _RoomsTab({required this.view, required this.bookings});

  @override
  Widget build(BuildContext context) {
    final bookingByBed = {
      for (final booking in bookings) '${booking['bed']}': booking,
    };
    final rooms = [
      ...view.rooms
    ]..sort((a, b) => view.roomName(a['id']).compareTo(view.roomName(b['id'])));
    final free = view.vacant.length;
    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          Wrap(spacing: 12, runSpacing: 8, children: [
            _Legend(AppTheme.successColor, 'Free ($free)'),
            _Legend(
                AppTheme.warningColor, 'Reserved (${view.reserved.length})'),
            _Legend(AppTheme.secondaryTextColor,
                'Occupied (${view.beds.length - free - view.reserved.length})'),
          ]),
          const SizedBox(height: 12),
          if (view.beds.isEmpty)
            const _EmptyState(
              icon: Icons.bed_outlined,
              title: 'No beds yet',
              message: 'The owner has not set up beds for this workspace.',
            ),
          for (final room in rooms)
            Builder(builder: (context) {
              final beds =
                  view.beds.where((bed) => bed['room'] == room['id']).toList();
              if (beds.isEmpty) return const SizedBox.shrink();
              final open = beds
                  .where((bed) => view.vacant.containsKey('${bed['id']}'))
                  .length;
              return Card(
                margin: const EdgeInsets.only(bottom: 10),
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                          child: Text(view.roomName(room['id']),
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 15)),
                        ),
                        _Tag('$open of ${beds.length} free',
                            color: open > 0
                                ? AppTheme.successColor
                                : AppTheme.secondaryTextColor),
                      ]),
                      const SizedBox(height: 10),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        for (final bed in beds)
                          _BedChip(
                            label: view.bedName(bed['id']).split(' · ').last,
                            state: view.vacant.containsKey('${bed['id']}')
                                ? _BedState.free
                                : view.reserved.contains('${bed['id']}')
                                    ? _BedState.reserved
                                    : _BedState.occupied,
                            who: view.tenantByBed['${bed['id']}']?['name'] ??
                                bookingByBed['${bed['id']}']?['name'],
                          ),
                      ]),
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }
}

enum _BedState { free, reserved, occupied }

class _BedChip extends StatelessWidget {
  final String label;
  final _BedState state;
  final Object? who;
  const _BedChip({required this.label, required this.state, this.who});

  @override
  Widget build(BuildContext context) {
    final color = switch (state) {
      _BedState.free => AppTheme.successColor,
      _BedState.reserved => AppTheme.warningColor,
      _BedState.occupied => AppTheme.secondaryTextColor,
    };
    final status = switch (state) {
      _BedState.free => 'Free',
      _BedState.reserved => 'Reserved',
      _BedState.occupied => 'Occupied',
    };
    return Container(
      constraints: const BoxConstraints(minWidth: 120, maxWidth: 200),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: .08),
        border: Border.all(color: color.withValues(alpha: .35)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.bed_outlined, size: 16, color: color),
          const SizedBox(width: 6),
          Flexible(
            child: Text(label,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 2),
        Text(who == null ? status : '$status · $who',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: color)),
      ]),
    );
  }
}

class _PaymentsTab extends StatefulWidget {
  final List<Map<String, dynamic>> payments;
  final bool enabled, canVoid;
  final void Function(Map<String, dynamic>) onVoid;
  const _PaymentsTab({
    required this.payments,
    required this.enabled,
    required this.canVoid,
    required this.onVoid,
  });

  @override
  State<_PaymentsTab> createState() => _PaymentsTabState();
}

class _PaymentsTabState extends State<_PaymentsTab>
    with AutomaticKeepAliveClientMixin {
  String _query = '';

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final query = _query.toLowerCase();
    final payments = widget.payments
        .where((payment) =>
            query.isEmpty ||
            '${payment['tenant_name'] ?? ''}'.toLowerCase().contains(query) ||
            '${payment['amount']}'.contains(query) ||
            '${payment['label'] ?? ''}'.toLowerCase().contains(query))
        .toList()
      ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    // Grouped by the month the money was received.
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final payment in payments) {
      final key = '${payment['date']}'.length >= 7
          ? '${payment['date']}'.substring(0, 7)
          : '${payment['month']}';
      groups.putIfAbsent(key, () => []).add(payment);
    }
    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          _SearchField(
            hint: 'Search by tenant, amount or label',
            onChanged: (value) => setState(() => _query = value.trim()),
          ),
          const SizedBox(height: 8),
          if (payments.isEmpty)
            _EmptyState(
              icon: Icons.payments_outlined,
              title: _query.isEmpty ? 'No payments yet' : 'No matches',
              message: _query.isEmpty
                  ? 'Payments recorded in this workspace appear here.'
                  : 'Try a different tenant name or amount.',
            ),
          for (final group in groups.entries) ...[
            _GroupHeader(
              title: _prettyMonth(group.key),
              trailing: _money(group.value.fold<num>(
                  0,
                  (sum, payment) =>
                      sum + (num.tryParse('${payment['amount']}') ?? 0))),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Column(children: [
                for (final payment in group.value)
                  _PaymentTile(
                    payment: payment,
                    onVoid: widget.canVoid && widget.enabled
                        ? () => widget.onVoid(payment)
                        : null,
                  ),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

class _PaymentTile extends StatelessWidget {
  final Map<String, dynamic> payment;
  final VoidCallback? onVoid;
  const _PaymentTile({required this.payment, this.onVoid});

  @override
  Widget build(BuildContext context) {
    final label = '${payment['label'] ?? ''}'.trim();
    return ListTile(
      leading: const CircleAvatar(
        radius: 18,
        backgroundColor: Color(0x1A008A05),
        child: Icon(Icons.check, size: 18, color: AppTheme.successColor),
      ),
      title: Text('${payment['tenant_name'] ?? payment['tenant']}',
          overflow: TextOverflow.ellipsis),
      subtitle: Text([
        label.isEmpty ? 'Rent for ${_prettyMonth(payment['month'])}' : label,
        _prettyDay(payment['date']),
      ].join(' · ')),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(_money(payment['amount']),
            style: const TextStyle(fontWeight: FontWeight.w700)),
        if (onVoid != null)
          IconButton(
            tooltip: 'Void payment',
            onPressed: onVoid,
            icon: const Icon(Icons.block, size: 18),
          ),
      ]),
    );
  }
}

class _ExpensesTab extends StatelessWidget {
  final List<Map<String, dynamic>> expenses;
  final String Function(Object?) roomName;
  const _ExpensesTab({required this.expenses, required this.roomName});

  @override
  Widget build(BuildContext context) {
    final sorted = [...expenses]
      ..sort((a, b) => '${b['date']}'.compareTo('${a['date']}'));
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final expense in sorted) {
      final date = '${expense['date']}';
      groups
          .putIfAbsent(date.length >= 7 ? date.substring(0, 7) : date, () => [])
          .add(expense);
    }
    return _Centered(
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
        children: [
          if (sorted.isEmpty)
            const _EmptyState(
              icon: Icons.receipt_long_outlined,
              title: 'No expenses yet',
              message: 'Record maintenance, bills and other room costs '
                  'with Add expense.',
            ),
          for (final group in groups.entries) ...[
            _GroupHeader(
              title: _prettyMonth(group.key),
              trailing: _money(group.value.fold<num>(
                  0,
                  (sum, expense) =>
                      sum + (num.tryParse('${expense['amount']}') ?? 0))),
            ),
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: Column(children: [
                for (final expense in group.value)
                  ListTile(
                    leading: CircleAvatar(
                      radius: 18,
                      backgroundColor:
                          AppTheme.primaryColor.withValues(alpha: .08),
                      child: Icon(_expenseIcon('${expense['type']}'),
                          size: 18, color: AppTheme.primaryColor),
                    ),
                    title: Text(
                        '${expense['description'] ?? ''}'.trim().isEmpty
                            ? _expenseTypeLabel('${expense['type']}')
                            : '${expense['description']}',
                        overflow: TextOverflow.ellipsis),
                    subtitle: Text(
                        '${roomName(expense['room'])} · ${_prettyDay(expense['date'])}',
                        overflow: TextOverflow.ellipsis),
                    trailing: Text(_money(expense['amount']),
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
              ]),
            ),
          ],
        ],
      ),
    );
  }
}

class _ChangeTile extends StatelessWidget {
  final Map<String, dynamic> change;
  final VoidCallback onReceipt, onDismiss;
  const _ChangeTile(
      {required this.change, required this.onReceipt, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    final fields = change['fields'] as Map? ?? const {};
    final state = change['state'];
    final action = '${change['action']}';
    final title = switch (action) {
      'collect' => 'Rent payment · ${_money(fields['amount'])}',
      'book' => 'New booking · ${fields['name'] ?? ''}',
      'check_in' => 'Check-in',
      'check_out' => 'Check-out',
      'assign_bed' => 'Bed change',
      'void_payment' => 'Voided payment',
      'edit_tenant' => 'Tenant details · ${fields['name'] ?? ''}',
      'add_expense' => 'Expense · ${_money(fields['amount'])}',
      _ => 'Workspace change',
    };
    final (icon, color, status) = switch (state) {
      'confirmed' => (
          Icons.check_circle_outline,
          AppTheme.successColor,
          'Synced'
        ),
      'rejected' => (
          Icons.error_outline,
          AppTheme.errorColor,
          '${change['error'] ?? 'Could not be saved'}'
        ),
      _ => (Icons.schedule, AppTheme.warningColor, 'Waiting to sync'),
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(icon, color: color),
      title: Text(title, overflow: TextOverflow.ellipsis),
      subtitle: Text(status),
      trailing: switch (state) {
        'confirmed' when action == 'collect' =>
          TextButton(onPressed: onReceipt, child: const Text('Receipt')),
        'rejected' ||
        'confirmed' =>
          TextButton(onPressed: onDismiss, child: const Text('Dismiss')),
        _ => null,
      },
    );
  }
}

// ---------------------------------------------------------------------------
// Dialogs

class _FormDialog extends StatefulWidget {
  final String title, confirm;
  final String? message;
  final List<_Field> fields;
  final Map<String, String> beds;
  const _FormDialog({
    required this.title,
    required this.fields,
    required this.beds,
    required this.confirm,
    this.message,
  });

  @override
  State<_FormDialog> createState() => _FormDialogState();
}

class _FormDialogState extends State<_FormDialog> {
  final _form = GlobalKey<FormState>();
  late final _controllers = {
    for (final field in widget.fields)
      field.key: TextEditingController(text: field.initial),
  };
  String? _bed;

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Form(
          key: _form,
          child: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (widget.message != null) ...[
                    Text(widget.message!,
                        style: const TextStyle(
                            color: AppTheme.secondaryTextColor)),
                    const SizedBox(height: 12),
                  ],
                  for (final field in widget.fields)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: switch (field.kind) {
                        _FieldKind.date || _FieldKind.pastDate => _DateField(
                            controller: _controllers[field.key]!,
                            label: field.label,
                            pastOnly: field.kind == _FieldKind.pastDate,
                          ),
                        _ => TextFormField(
                            controller: _controllers[field.key],
                            autofocus: field == widget.fields.first,
                            keyboardType: field.kind == _FieldKind.phone
                                ? TextInputType.phone
                                : TextInputType.text,
                            textCapitalization: field.kind == _FieldKind.text
                                ? TextCapitalization.words
                                : TextCapitalization.none,
                            decoration: InputDecoration(
                              labelText: field.label,
                              prefixIcon: field.kind == _FieldKind.phone
                                  ? const Icon(Icons.phone_outlined)
                                  : null,
                              border: const OutlineInputBorder(),
                            ),
                            validator: (value) {
                              final text = value?.trim() ?? '';
                              if (text.isEmpty) return 'Required';
                              if (field.kind == _FieldKind.phone &&
                                  !RegExp(r'^[+\d\s().-]{6,32}$')
                                      .hasMatch(text)) {
                                return 'Enter a valid phone number';
                              }
                              return null;
                            },
                          ),
                      },
                    ),
                  if (widget.beds.isNotEmpty)
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: _bed,
                      decoration: const InputDecoration(
                        labelText: 'Bed',
                        prefixIcon: Icon(Icons.bed_outlined),
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final entry in widget.beds.entries)
                          DropdownMenuItem(
                            value: entry.key,
                            child: Text(entry.value,
                                overflow: TextOverflow.ellipsis),
                          ),
                      ],
                      validator: (value) =>
                          value == null ? 'Choose a bed' : null,
                      onChanged: (value) => setState(() => _bed = value),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              Navigator.pop(context, {
                for (final entry in _controllers.entries)
                  entry.key: entry.value.text.trim(),
                if (_bed != null) 'bed': _bed,
              });
            },
            child: Text(widget.confirm),
          ),
        ],
      );
}

/// A date chosen from a calendar, stored as YYYY-MM-DD.
class _DateField extends StatelessWidget {
  final TextEditingController controller;
  final String label;

  /// Only today or earlier (payments, expenses, check-outs).
  final bool pastOnly;
  const _DateField(
      {required this.controller, required this.label, this.pastOnly = false});

  @override
  Widget build(BuildContext context) => TextFormField(
        controller: controller,
        readOnly: true,
        decoration: InputDecoration(
          labelText: label,
          prefixIcon: const Icon(Icons.calendar_today_outlined),
          border: const OutlineInputBorder(),
        ),
        onTap: () async {
          final today = DateTime.parse(_day());
          final current = DateTime.tryParse(controller.text) ?? today;
          final picked = await showDatePicker(
            context: context,
            initialDate: pastOnly && current.isAfter(today) ? today : current,
            firstDate: DateTime(today.year - 2),
            lastDate: pastOnly ? today : DateTime(today.year + 2),
          );
          if (picked != null) {
            controller.text = DateFormat('yyyy-MM-dd').format(picked);
          }
        },
        validator: (value) {
          final date = DateTime.tryParse(value ?? '');
          if (date == null) return 'Choose a date';
          if (pastOnly && value!.compareTo(_day()) > 0) {
            return 'The date cannot be in the future';
          }
          return null;
        },
      );
}

class _CollectRentDialog extends StatefulWidget {
  final String workspace;
  final Map<String, dynamic> tenant;
  final bool offline;
  const _CollectRentDialog(
      {required this.workspace, required this.tenant, required this.offline});

  @override
  State<_CollectRentDialog> createState() => _CollectRentDialogState();
}

class _CollectRentDialogState extends State<_CollectRentDialog> {
  String _month = _day().substring(0, 7);
  final _date = TextEditingController(text: _day());
  final _amount = TextEditingController();
  String? _loadedMonth;
  String? _error;
  num? _due;
  bool _loading = false;
  bool _lookupUnavailable = false;

  /// The last 12 months, this month and next month, newest first.
  late final List<String> _months = () {
    final today = DateTime.parse(_day());
    return [
      for (var offset = 1; offset >= -12; offset--)
        DateFormat('yyyy-MM')
            .format(DateTime(today.year, today.month + offset, 1)),
    ];
  }();

  @override
  void initState() {
    super.initState();
    // The date comes from a picker; rebuild so the button state follows it.
    _date.addListener(() => setState(() {}));
    if (!widget.offline) _loadDue();
  }

  @override
  void dispose() {
    _date.dispose();
    _amount.dispose();
    super.dispose();
  }

  Future<void> _loadDue() async {
    final month = _month;
    setState(() {
      _loading = true;
      _error = null;
      _loadedMonth = null;
      _due = null;
    });
    try {
      final result = await EmployeeService.call('rent_due', {
        'workspace': widget.workspace,
        'tenant': '${widget.tenant['id']}',
        'month': month,
      });
      if (mounted && _month == month) {
        setState(() {
          _due = result['due'] as num;
          _loadedMonth = month;
          _lookupUnavailable = false;
          _amount.text = _due! > 0 ? _due!.toStringAsFixed(2) : '';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = _errorText(error);
          _lookupUnavailable = EmployeeOfflineStore.canUseCache(error);
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final amount = double.tryParse(_amount.text.trim());
    final manualAmount = widget.offline || _lookupUnavailable;
    final paidOn = _date.text.trim();
    final parsedDate = DateTime.tryParse(paidOn);
    final validDate =
        parsedDate?.toIso8601String().split('T').first == paidOn &&
            paidOn.compareTo(_day()) <= 0;
    final validAmount = amount != null &&
        amount.isFinite &&
        amount > 0 &&
        amount <= 1000000 &&
        (amount * 100 - (amount * 100).round()).abs() <= 0.000001;
    final ready = !_loading &&
        (manualAmount || _loadedMonth == _month) &&
        validAmount &&
        validDate;
    return AlertDialog(
      title: const Text('Collect rent'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                _Initials('${widget.tenant['name']}'),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('${widget.tenant['name']}',
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, fontSize: 16)),
                ),
              ]),
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _month,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Rent month',
                  prefixIcon: Icon(Icons.calendar_month_outlined),
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final month in _months)
                    DropdownMenuItem(
                        value: month, child: Text(_prettyMonth(month))),
                ],
                onChanged: (value) {
                  if (value == null || value == _month) return;
                  setState(() => _month = value);
                  if (!widget.offline) _loadDue();
                },
              ),
              const SizedBox(height: 12),
              if (_loading) const LinearProgressIndicator(),
              if (_loadedMonth == _month && _due != null)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (_due! > 0
                            ? AppTheme.warningColor
                            : AppTheme.successColor)
                        .withValues(alpha: .1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(children: [
                    Expanded(
                      child: Text(
                          _due! > 0
                              ? 'Due for ${_prettyMonth(_month)}: ${_money(_due)}'
                              : '${_prettyMonth(_month)} is fully paid.',
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                    ),
                    if (_due! > 0)
                      TextButton(
                        onPressed: () => setState(
                            () => _amount.text = _due!.toStringAsFixed(2)),
                        child: const Text('Full amount'),
                      ),
                  ]),
                ),
              if (_error != null && !manualAmount)
                _Banner(
                  icon: Icons.error_outline,
                  color: AppTheme.errorColor,
                  text: _error!,
                  action: 'Retry',
                  onAction: _loading ? null : _loadDue,
                ),
              if (manualAmount)
                const _Banner(
                  icon: Icons.cloud_off_outlined,
                  color: AppTheme.warningColor,
                  text: 'The rent balance is unavailable offline. Enter the '
                      'amount received; the receipt is ready after sync.',
                ),
              const SizedBox(height: 12),
              TextField(
                controller: _amount,
                autofocus: manualAmount,
                decoration: InputDecoration(
                  labelText: 'Amount received',
                  prefixText: '$_currency ',
                  border: OutlineInputBorder(),
                ),
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 12),
              _DateField(controller: _date, label: 'Paid on', pastOnly: true),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton.icon(
          onPressed: !ready
              ? null
              : () => Navigator.pop(context, {
                    'tenant': '${widget.tenant['id']}',
                    'month': _month,
                    'amount': amount,
                    'date': paidOn,
                  }),
          icon: const Icon(Icons.check),
          label:
              Text(validAmount ? 'Record ${_money(amount)}' : 'Record payment'),
        ),
      ],
    );
  }
}

String _expenseTypeLabel(String type) => switch (type.toUpperCase()) {
      'RENT' => 'Rent to landlord',
      'SEWA' => 'Electricity & water',
      'MAINTENANCE' => 'Maintenance',
      'INTERNET' => 'Internet',
      'CLEANING' => 'Cleaning',
      'REFUND' => 'Refund',
      _ => 'Other',
    };

IconData _expenseIcon(String type) => switch (type.toUpperCase()) {
      'RENT' => Icons.home_work_outlined,
      'SEWA' => Icons.bolt_outlined,
      'MAINTENANCE' => Icons.build_outlined,
      'INTERNET' => Icons.wifi,
      'CLEANING' => Icons.cleaning_services_outlined,
      _ => Icons.receipt_long_outlined,
    };

/// Records one room expense: room, type, amount, date and an optional note.
class _ExpenseDialog extends StatefulWidget {
  final Map<String, String> rooms;
  final List<String> types;
  const _ExpenseDialog({required this.rooms, required this.types});

  @override
  State<_ExpenseDialog> createState() => _ExpenseDialogState();
}

class _ExpenseDialogState extends State<_ExpenseDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _date = TextEditingController(text: _day());
  final _description = TextEditingController();
  String? _room;
  late String _type =
      widget.types.contains('MAINTENANCE') ? 'MAINTENANCE' : widget.types.first;

  @override
  void dispose() {
    _amount.dispose();
    _date.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Add expense'),
        content: Form(
          key: _form,
          child: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Type',
                      style: TextStyle(color: AppTheme.secondaryTextColor)),
                  const SizedBox(height: 8),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final type in widget.types)
                      ChoiceChip(
                        avatar: Icon(_expenseIcon(type), size: 16),
                        label: Text(_expenseTypeLabel(type)),
                        selected: _type == type,
                        onSelected: (_) => setState(() => _type = type),
                      ),
                  ]),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _room,
                    decoration: const InputDecoration(
                      labelText: 'Room',
                      prefixIcon: Icon(Icons.meeting_room_outlined),
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final room in widget.rooms.entries)
                        DropdownMenuItem(
                          value: room.key,
                          child:
                              Text(room.value, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                    validator: (value) =>
                        value == null ? 'Choose a room' : null,
                    onChanged: (value) => setState(() => _room = value),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _amount,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: 'Amount',
                      prefixText: '$_currency ',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) {
                      final amount = double.tryParse(value?.trim() ?? '');
                      if (amount == null || amount <= 0) {
                        return 'Enter an amount';
                      }
                      if ((amount * 100 - (amount * 100).round()).abs() >
                          0.000001) {
                        return 'Use up to two decimal places';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  _DateField(controller: _date, label: 'Date', pastOnly: true),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _description,
                    maxLength: 200,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                      hintText: 'e.g. AC repair, October bill',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!_form.currentState!.validate()) return;
              final note = _description.text.trim();
              Navigator.pop(context, {
                'room': _room,
                'type': _type,
                'amount': double.parse(_amount.text.trim()),
                'date': _date.text.trim(),
                if (note.isNotEmpty) 'description': note,
              });
            },
            child: const Text('Save expense'),
          ),
        ],
      );
}

// ---------------------------------------------------------------------------
// Small shared pieces

/// Keeps content readable on wide screens.
class _Centered extends StatelessWidget {
  final Widget child;
  const _Centered({required this.child});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860),
          child: child,
        ),
      );
}

class _Banner extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String text;
  final String? action;
  final VoidCallback? onAction;
  final EdgeInsets margin;
  const _Banner({
    required this.icon,
    required this.color,
    required this.text,
    this.action,
    this.onAction,
    this.margin = const EdgeInsets.only(bottom: 12),
  });

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: .3)),
        ),
        child: Row(children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 10),
          Expanded(child: Text(text)),
          if (action != null)
            TextButton(onPressed: onAction, child: Text(action!))
          else
            const SizedBox(width: 8),
        ]),
      );
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title, message;
  const _EmptyState(
      {required this.icon, required this.title, required this.message});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 16),
        child: Column(children: [
          Icon(icon, size: 48, color: AppTheme.softGrey),
          const SizedBox(height: 12),
          Text(title,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(color: AppTheme.secondaryTextColor)),
        ]),
      );
}

class _SectionLabel extends StatelessWidget {
  final String text;
  const _SectionLabel(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w700)),
      );
}

class _GroupHeader extends StatelessWidget {
  final String title, trailing;
  const _GroupHeader({required this.title, required this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Row(children: [
          Expanded(
            child: Text(title,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
          ),
          Text(trailing,
              style: const TextStyle(
                  color: AppTheme.secondaryTextColor,
                  fontWeight: FontWeight.w600)),
        ]),
      );
}

class _Muted extends StatelessWidget {
  final String text;
  const _Muted(this.text);

  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: AppTheme.secondaryTextColor));
}

class _Tag extends StatelessWidget {
  final String text;
  final Color color;
  const _Tag(this.text, {required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(text,
            style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600, color: color)),
      );
}

class _Initials extends StatelessWidget {
  final String name;
  final double size;
  const _Initials(this.name, {this.size = 40});

  @override
  Widget build(BuildContext context) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: AppTheme.primaryColor.withValues(alpha: .1),
      child: Text(initials.isEmpty ? '?' : initials,
          style: TextStyle(
              color: AppTheme.primaryColor,
              fontWeight: FontWeight.w700,
              fontSize: size * .36)),
    );
  }
}

class _Stat extends StatelessWidget {
  final IconData icon;
  final String value, label;
  final Color color;
  const _Stat(this.icon, this.value, this.label, this.color);

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 10),
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(value,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w800)),
              ),
              Text(label,
                  maxLines: 2,
                  style: const TextStyle(
                      color: AppTheme.secondaryTextColor, fontSize: 13)),
            ],
          ),
        ),
      );
}

class _Legend extends StatelessWidget {
  final Color color;
  final String label;
  const _Legend(this.color, this.label);

  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(label, style: const TextStyle(fontSize: 13)),
      ]);
}

class _SearchField extends StatelessWidget {
  final String hint;
  final ValueChanged<String> onChanged;
  const _SearchField({required this.hint, required this.onChanged});

  @override
  Widget build(BuildContext context) => TextField(
        onChanged: onChanged,
        decoration: InputDecoration(
          hintText: hint,
          prefixIcon: const Icon(Icons.search),
          isDense: true,
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(28),
            borderSide: BorderSide.none,
          ),
        ),
      );
}
