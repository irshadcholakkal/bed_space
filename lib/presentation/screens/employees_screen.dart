import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/employee_service.dart';
import '../../data/services/google_auth_service.dart';
import '../../data/services/saas_service.dart';
import '../theme/app_theme.dart';
import '../widgets/page_status.dart';
import '../../data/services/app_currency.dart';

/// The owner's team: who can work in this workspace, what each person may do,
/// and what they have done.
class EmployeesScreen extends StatefulWidget {
  const EmployeesScreen({super.key});

  @override
  State<EmployeesScreen> createState() => _EmployeesScreenState();
}

class _EmployeesScreenState extends State<EmployeesScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  bool _busy = true;
  bool _checking = false;
  String? _sheetTitle;
  String? _activityFilter;

  @override
  void initState() {
    super.initState();
    _run(() async {});
    _checkPrivacy();
  }

  /// Who besides the owner can open the spreadsheet directly in Google.
  Map<String, dynamic>? _privacy;
  bool _privacyBusy = false;
  String? _privacyError;

  Future<void> _checkPrivacy({bool lockDown = false}) async {
    setState(() {
      _privacyBusy = true;
      _privacyError = null;
    });
    try {
      final result = await EmployeeService.call(
          lockDown ? 'make_private' : 'sheet_privacy');
      if (!mounted) return;
      setState(() => _privacy = result);
      if (lockDown) {
        final failed = (result['failed'] as List? ?? const []).cast<Object>();
        _say(failed.isEmpty
            ? 'Done. Only you can open your spreadsheet now.'
            : 'Some sharing could not be removed: ${failed.join(', ')}. '
                'Remove it in Google Drive.');
      }
    } catch (error) {
      if (mounted) {
        setState(() => _privacyError = error is EmployeeRequestException
            ? error.message
            : 'Could not check who can open your spreadsheet.');
      }
    } finally {
      if (mounted) setState(() => _privacyBusy = false);
    }
  }

  Future<void> _makePrivate() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.lock_outline),
        title: const Text('Make your spreadsheet private?'),
        content: const Text(
            'Everyone except you loses direct access to the spreadsheet and '
            'its Drive folder in Google. Your team keeps working through '
            'Bedspace with the permissions you gave them.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Make private')),
        ],
      ),
    );
    if (ok == true && mounted) await _checkPrivacy(lockDown: true);
  }

  Map<String, dynamic> get _names =>
      Map<String, dynamic>.from(_data?['names'] as Map? ?? const {});

  String _nameOf(Object? email) => '${_names['$email'] ?? email ?? ''}';

  void _say(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      final data = await EmployeeService.call('members');
      if (mounted) setState(() => _data = data);
    } catch (error) {
      if (mounted) {
        setState(() => _error = error is EmployeeRequestException
            ? error.message
            : 'Employee access is unavailable. Please try again.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Confirms employees can open the spreadsheet right now.
  Future<void> _checkAccess() async {
    setState(() => _checking = true);
    try {
      final result = await EmployeeService.call('connect');
      if (!mounted) return;
      setState(() {
        _data = {...?_data, ...result};
        _sheetTitle = '${result['title'] ?? ''}'.trim();
      });
      _say('Employees can open your spreadsheet.');
    } catch (error) {
      if (!mounted) return;
      _say(error is EmployeeRequestException
          ? error.message
          : 'Could not reach your spreadsheet. Try again.');
      await _run(() async {});
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  Future<void> _reconnectGoogle() async {
    try {
      // Opens Google; the app returns here with a fresh connection.
      await GoogleAuthService().signIn();
    } catch (error) {
      if (mounted) _say('$error');
    }
  }

  Future<void> _invite() async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _InviteSheet(),
    );
    if (result == null || !mounted) return;
    Map<String, dynamic>? invited;
    await _run(() async {
      invited = await EmployeeService.call('invite', result);
    });
    if (invited != null && mounted) {
      await _shareInvite('${result['email']}',
          password: invited!['temp_password'] as String?,
          existingAccount: invited!['existing_account'] == true);
    }
  }

  Future<void> _editPermissions(Map<String, dynamic> member) async {
    final result = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) =>
          _InviteSheet(member: member, name: _nameOf(member['email'])),
    );
    if (result == null || !mounted) return;
    await _run(() => EmployeeService.call('update', {
          'id': member['id'],
          'permissions': result['permissions'],
        }));
  }

  Future<void> _remove(Map<String, dynamic> member) async {
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.person_remove_outlined,
            color: AppTheme.errorColor),
        title: const Text('Remove access?'),
        content: Text(
            '${_nameOf(member['email'])} can no longer open this workspace. '
            'Their past activity stays in the history.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    await _run(() => EmployeeService.call('remove', {'id': member['id']}));
  }

  Future<void> _resetPassword(Map<String, dynamic> member) async {
    final name = _nameOf(member['email']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        icon: const Icon(Icons.key_outlined),
        title: const Text('Reset temporary password?'),
        content: Text('$name gets a new temporary password and must choose '
            'their own again at the next sign-in. Their current password stops '
            'working.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Reset')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    Map<String, dynamic>? result;
    await _run(() async {
      result =
          await EmployeeService.call('reset_password', {'id': member['id']});
    });
    if (result != null && mounted) {
      await _shareInvite('${member['email']}',
          password: result!['temp_password'] as String?);
    }
  }

  /// The team sign-in page, with the invited email filled in.
  String _inviteLink(String email) => Uri.parse(SaasService.authRedirectUrl)
      .resolve('join')
      .replace(queryParameters: {'email': email}).toString();

  String _inviteMessage(String email, {String? password}) =>
      'You have been invited to work in our Bedspace workspace.\n\n'
      '1. Open ${_inviteLink(email)}\n'
      '2. Sign in with $email\n'
      '${password == null ? '' : '   Temporary password: $password\n'
          '   (you will choose your own password right after)\n'}'
      '3. Tap Join';

  /// The member's saved temporary password (until they change it).
  String? _tempPasswordOf(String email) {
    for (final member in EmployeeService.rows(_data ?? const {}, 'members')) {
      if (member['email'] == email) return member['temp_password'] as String?;
    }
    return null;
  }

  Future<void> _shareInvite(String email,
      {String? password, bool existingAccount = false}) {
    password ??= _tempPasswordOf(email);
    final message = _inviteMessage(email, password: password);
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.mark_email_read_outlined,
                  size: 36, color: AppTheme.successColor),
              const SizedBox(height: 12),
              Text(password == null ? 'Invitation ready' : 'Account ready',
                  style: Theme.of(sheet)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(
                  password != null
                      ? 'Send $email the link and this temporary password. '
                          'They sign in with it and choose their own password '
                          'straight away.'
                      : existingAccount
                          ? '$email already has a Bedspace account. They sign '
                              'in with their own password and tap Join.'
                          : 'Send this link to $email. They sign in with that '
                              'email and tap Join.',
                  style: const TextStyle(color: AppTheme.secondaryTextColor)),
              const SizedBox(height: 16),
              if (password != null) ...[
                _TempPassword(
                    password: password,
                    onCopied: () {
                      if (mounted) _say('Temporary password copied.');
                    }),
                const SizedBox(height: 12),
              ],
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppTheme.softGrey.withValues(alpha: .35),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  Expanded(
                    child: SelectableText(_inviteLink(email),
                        style: const TextStyle(fontSize: 13)),
                  ),
                  IconButton(
                    tooltip: 'Copy invitation',
                    icon: const Icon(Icons.copy, size: 18),
                    onPressed: () async {
                      await Clipboard.setData(ClipboardData(text: message));
                      if (sheet.mounted) Navigator.pop(sheet);
                      if (mounted) _say('Invitation copied.');
                    },
                  ),
                ]),
              ),
              const SizedBox(height: 16),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () => launchUrl(
                      Uri.parse('https://wa.me/?text='
                          '${Uri.encodeComponent(message)}'),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.chat_outlined, size: 18),
                  label: const Text('WhatsApp'),
                ),
                OutlinedButton.icon(
                  onPressed: () => launchUrl(Uri(
                    scheme: 'mailto',
                    path: email,
                    query:
                        'subject=${Uri.encodeComponent('Bedspace invitation')}'
                        '&body=${Uri.encodeComponent(message)}',
                  )),
                  icon: const Icon(Icons.email_outlined, size: 18),
                  label: const Text('Email'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(sheet),
                  child: const Text('Done'),
                ),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  /// Setup details stay folded while everything is fine.
  bool _setupOpen = false;

  /// 'all', 'active' or 'invited'.
  String _peopleFilter = 'all';

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final members = EmployeeService.rows(data ?? const {}, 'members')
      ..sort((a, b) {
        // Invitations waiting for a reply first, then by name.
        final pendingFirst = (a['employee_id'] == null ? 0 : 1)
            .compareTo(b['employee_id'] == null ? 0 : 1);
        return pendingFirst != 0
            ? pendingFirst
            : _nameOf(a['email'])
                .toLowerCase()
                .compareTo(_nameOf(b['email']).toLowerCase());
      });
    final pending = members.where((m) => m['employee_id'] == null).length;
    final canInvite = data != null && data['access'] != 'no_sheet';
    final activity = EmployeeService.rows(data ?? const {}, 'activity')
        .where((e) => e['completed_at'] != null)
        .toList()
      ..sort(
          (a, b) => '${b['completed_at']}'.compareTo('${a['completed_at']}'));
    final lastSeen = <String, DateTime>{};
    for (final entry in activity) {
      lastSeen.putIfAbsent('${entry['employee_email']}',
          () => DateTime.parse('${entry['completed_at']}').toLocal());
    }
    final weekAgo = DateTime.now().subtract(const Duration(days: 7));
    final actionsThisWeek = activity
        .where((e) =>
            DateTime.parse('${e['completed_at']}').toLocal().isAfter(weekAgo))
        .length;
    final accessReady = data != null &&
        '${data['access'] ?? (data['connected'] == true ? 'ready' : '')}' ==
            'ready';
    final privacyShared = _privacy != null &&
        EmployeeService.rows(_privacy!, 'files')
            .any((file) => EmployeeService.rows(file, 'shared').isNotEmpty);
    final setupNeedsAttention =
        !accessReady || privacyShared || _privacyError != null;
    final shownMembers = members
        .where((m) => switch (_peopleFilter) {
              'active' => m['employee_id'] != null,
              'invited' => m['employee_id'] == null,
              _ => true,
            })
        .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Team'),
        actions: [
          IconButton(
            tooltip: 'Workspaces I work in',
            onPressed: () => context.push('/employee-workspaces'),
            icon: const Icon(Icons.work_outline),
          ),
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: data == null
          ? null
          : FloatingActionButton.extended(
              onPressed: _busy || !canInvite ? null : _invite,
              icon: const Icon(Icons.person_add_alt_1),
              label: const Text('Invite'),
            ),
      body: data == null
          ? (_busy
              ? const SkeletonList(header: false, items: 4)
              : PageError(
                  error: _error ?? 'Employee access is unavailable.',
                  onRetry: () => _run(() async {})))
          : RefreshIndicator(
              onRefresh: () => _busy ? Future.value() : _run(() async {}),
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 860),
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                    children: [
                      SizedBox(
                        height: 3,
                        child: _busy
                            ? const LinearProgressIndicator(minHeight: 3)
                            : null,
                      ),
                      const SizedBox(height: 4),
                      if (_error != null)
                        _Notice(
                          icon: Icons.error_outline,
                          color: AppTheme.errorColor,
                          title: _error!,
                        ),
                      // At a glance.
                      Row(children: [
                        Expanded(
                            child: _Stat(
                                value: '${members.length - pending}',
                                label: 'Active',
                                icon: Icons.check_circle_outline,
                                color: AppTheme.successColor)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _Stat(
                                value: '$pending',
                                label: 'Invited',
                                icon: Icons.schedule,
                                color: pending > 0
                                    ? AppTheme.warningColor
                                    : AppTheme.secondaryTextColor)),
                        const SizedBox(width: 8),
                        Expanded(
                            child: _Stat(
                                value: '$actionsThisWeek',
                                label: 'Actions · 7 days',
                                icon: Icons.bolt_outlined,
                                color: AppTheme.secondaryColor)),
                      ]),
                      const SizedBox(height: 16),
                      // Setup: one line while all is well, details on demand
                      // or whenever something needs fixing.
                      _SetupSummary(
                        ready: !setupNeedsAttention,
                        checking: _privacyBusy && _privacy == null,
                        open: _setupOpen || setupNeedsAttention,
                        onToggle: setupNeedsAttention
                            ? null
                            : () => setState(() => _setupOpen = !_setupOpen),
                      ),
                      if (_setupOpen || setupNeedsAttention) ...[
                        const SizedBox(height: 8),
                        _AccessCard(
                          data: data,
                          title: _sheetTitle,
                          checking: _checking,
                          onCheck: _checking ? null : _checkAccess,
                          onReconnect: _reconnectGoogle,
                        ),
                        const SizedBox(height: 8),
                        _PrivacyCard(
                          privacy: _privacy,
                          busy: _privacyBusy,
                          error: _privacyError,
                          onCheck: _privacyBusy ? null : () => _checkPrivacy(),
                          onMakePrivate: _privacyBusy ? null : _makePrivate,
                        ),
                      ],
                      const SizedBox(height: 24),
                      _SectionTitle('People',
                          trailing: members.isEmpty
                              ? null
                              : '${members.length} '
                                  '${members.length == 1 ? 'person' : 'people'}'),
                      if (pending > 0 && members.length > pending) ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(children: [
                            for (final (key, label) in [
                              ('all', 'All'),
                              ('active', 'Active'),
                              ('invited', 'Invited · $pending'),
                            ]) ...[
                              ChoiceChip(
                                label: Text(label),
                                selected: _peopleFilter == key,
                                onSelected: (_) =>
                                    setState(() => _peopleFilter = key),
                              ),
                              const SizedBox(width: 6),
                            ],
                          ]),
                        ),
                      ],
                      const SizedBox(height: 8),
                      if (members.isEmpty)
                        _EmptyTeam(
                            onInvite: _busy || !canInvite ? null : _invite)
                      else
                        _Group(children: [
                          for (final member in shownMembers)
                            _MemberTile(
                              member: member,
                              name: _nameOf(member['email']),
                              lastSeen: lastSeen['${member['email']}'],
                              busy: _busy,
                              onEdit: () => _editPermissions(member),
                              onShare: () => _shareInvite('${member['email']}'),
                              onRemove: () => _remove(member),
                              onResetPassword: () => _resetPassword(member),
                              onCopied: () =>
                                  _say('Temporary password copied.'),
                            ),
                        ]),
                      // Sign-in help while it matters: no team yet, or
                      // someone still has a temporary password to use.
                      if (members.isEmpty ||
                          members.any((m) => m['temp_password'] is String)) ...[
                        const SizedBox(height: 16),
                        const _SignInHint(),
                      ],
                      const SizedBox(height: 28),
                      _Activity(
                        entries: activity,
                        nameOf: _nameOf,
                        filter: _activityFilter,
                        onFilter: (email) =>
                            setState(() => _activityFilter = email),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

// ---------------------------------------------------------------------------

/// Whether the spreadsheet is owner-only in Google, and a one-tap fix if not.
class _PrivacyCard extends StatelessWidget {
  final Map<String, dynamic>? privacy;
  final bool busy;
  final String? error;
  final VoidCallback? onCheck, onMakePrivate;
  const _PrivacyCard({
    required this.privacy,
    required this.busy,
    required this.error,
    required this.onCheck,
    required this.onMakePrivate,
  });

  static const _roles = {
    'writer': 'can edit',
    'commenter': 'can comment',
    'reader': 'can view',
    'fileOrganizer': 'can organise',
    'organizer': 'can manage',
  };

  @override
  Widget build(BuildContext context) {
    final files = EmployeeService.rows(privacy ?? const {}, 'files');
    final shares = [
      for (final file in files)
        for (final share in EmployeeService.rows(file, 'shared'))
          (file: '${file['kind']}', share: share),
    ];
    final unchecked = files.any((file) => file['checked'] != true);
    final isPrivate = privacy != null && shares.isEmpty;
    final (icon, color, title, body) = privacy == null
        ? (
            Icons.shield_outlined,
            AppTheme.secondaryTextColor,
            busy
                ? 'Checking who can open your spreadsheet…'
                : 'Spreadsheet privacy',
            error ?? 'Make sure only you can open the spreadsheet in Google.',
          )
        : isPrivate
            ? (
                Icons.lock,
                AppTheme.successColor,
                'Only you can open your spreadsheet',
                unchecked
                    ? 'Your spreadsheet is private. Bedspace could not check '
                        'every file; review sharing in Google Drive to be sure.'
                    : 'Employees cannot open it in Google Sheets. They only see '
                        'what you allow, through Bedspace.',
              )
            : (
                Icons.lock_open,
                AppTheme.errorColor,
                'Your spreadsheet is shared in Google',
                'These people can open your data directly in Google, outside '
                    'the permissions you set here.',
              );
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: .35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: .12),
                child: busy
                    ? SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: color))
                    : Icon(icon, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(body,
                        style: const TextStyle(
                            color: AppTheme.secondaryTextColor)),
                  ],
                ),
              ),
            ]),
            if (shares.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final item in shares)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                      item.share['type'] == 'anyone'
                          ? Icons.public
                          : item.share['type'] == 'domain'
                              ? Icons.domain
                              : Icons.person_outline,
                      color: AppTheme.errorColor),
                  title: Text('${item.share['who']}',
                      overflow: TextOverflow.ellipsis),
                  subtitle: Text([
                    _roles['${item.share['role']}'] ?? 'has access',
                    item.file == 'folder'
                        ? 'via the Drive folder'
                        : 'spreadsheet',
                    if (item.share['inherited'] == true) 'from a parent folder',
                  ].join(' · ')),
                ),
            ],
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (shares.isNotEmpty)
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                      backgroundColor: AppTheme.errorColor),
                  onPressed: onMakePrivate,
                  icon: const Icon(Icons.lock_outline, size: 18),
                  label: const Text('Make private'),
                ),
              OutlinedButton.icon(
                onPressed: onCheck,
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(privacy == null ? 'Check now' : 'Check again'),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

/// Which spreadsheet employees work in, and whether they can reach it.
class _AccessCard extends StatelessWidget {
  final Map<String, dynamic> data;
  final String? title;
  final bool checking;
  final VoidCallback? onCheck;
  final VoidCallback onReconnect;
  const _AccessCard({
    required this.data,
    required this.title,
    required this.checking,
    required this.onCheck,
    required this.onReconnect,
  });

  @override
  Widget build(BuildContext context) {
    final access =
        '${data['access'] ?? (data['connected'] == true ? 'ready' : 'reconnect')}';
    final sheet = data['sheet'] as Map?;
    final (icon, color, heading, body) = switch (access) {
      'ready' => (
          Icons.verified_outlined,
          AppTheme.successColor,
          'Employees can open your spreadsheet',
          'Everyone you invite works in your current spreadsheet. '
              'If you switch spreadsheets, they follow automatically.',
        ),
      'no_sheet' => (
          Icons.table_chart_outlined,
          AppTheme.warningColor,
          'Set up your spreadsheet first',
          'Create or connect your workspace spreadsheet, then invite your team.',
        ),
      _ => (
          Icons.link_off,
          AppTheme.warningColor,
          'Reconnect Google to give employees access',
          'Your Google connection has expired, so employees cannot open your '
              'spreadsheet. Sign in with Google again to fix it.',
        ),
    };
    final sheetId = '${sheet?['spreadsheet_id'] ?? ''}';
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: color.withValues(alpha: .35)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              CircleAvatar(
                backgroundColor: color.withValues(alpha: .12),
                child: Icon(icon, color: color),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(heading,
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 15)),
                    const SizedBox(height: 4),
                    Text(body,
                        style: const TextStyle(
                            color: AppTheme.secondaryTextColor)),
                  ],
                ),
              ),
            ]),
            if (sheetId.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: AppTheme.softGrey.withValues(alpha: .3),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(children: [
                  const Icon(Icons.grid_on,
                      size: 18, color: AppTheme.successColor),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                            title?.isNotEmpty == true
                                ? title!
                                : 'Workspace spreadsheet',
                            overflow: TextOverflow.ellipsis,
                            style:
                                const TextStyle(fontWeight: FontWeight.w600)),
                        Text('${sheet?['google_email'] ?? ''}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12,
                                color: AppTheme.secondaryTextColor)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Open in Google Sheets',
                    icon: const Icon(Icons.open_in_new, size: 18),
                    onPressed: () => launchUrl(
                        Uri.https(
                            'docs.google.com', '/spreadsheets/d/$sheetId/edit'),
                        mode: LaunchMode.externalApplication),
                  ),
                ]),
              ),
            ],
            if (access != 'no_sheet') ...[
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                if (access != 'ready')
                  FilledButton.icon(
                    onPressed: onReconnect,
                    icon: const Icon(Icons.login, size: 18),
                    label: const Text('Reconnect Google'),
                  ),
                OutlinedButton.icon(
                  onPressed: onCheck,
                  icon: checking
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.fact_check_outlined, size: 18),
                  label: Text(checking ? 'Checking…' : 'Test employee access'),
                ),
              ]),
            ],
          ],
        ),
      ),
    );
  }
}

const _line = Color(0xFFEDEDED);

/// "2h ago", "Yesterday", "3 Dec".
String _ago(DateTime time) {
  final gap = DateTime.now().difference(time);
  if (gap.inMinutes < 1) return 'just now';
  if (gap.inMinutes < 60) return '${gap.inMinutes}m ago';
  if (gap.inHours < 24) return '${gap.inHours}h ago';
  if (gap.inDays == 1) return 'yesterday';
  if (gap.inDays < 7) return '${gap.inDays}d ago';
  return DateFormat('d MMM').format(time);
}

/// A section heading with optional muted text on the right.
class _SectionTitle extends StatelessWidget {
  final String title;
  final String? trailing;
  const _SectionTitle(this.title, {this.trailing});

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: Text(title,
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700)),
        ),
        if (trailing != null)
          Text(trailing!,
              style: const TextStyle(
                  fontSize: 13, color: AppTheme.secondaryTextColor)),
      ]);
}

/// Rows in one bordered card, separated by hairlines.
class _Group extends StatelessWidget {
  final List<Widget> children;
  const _Group({required this.children});

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: _line)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const Divider(height: 1, indent: 72, color: _line),
            children[i],
          ],
        ]),
      );
}

/// One number at the top of the screen.
class _Stat extends StatelessWidget {
  final String value, label;
  final IconData icon;
  final Color color;
  const _Stat(
      {required this.value,
      required this.label,
      required this.icon,
      required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _line),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(height: 8),
          Text(value,
              style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textColor)),
          Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 12, color: AppTheme.secondaryTextColor)),
        ]),
      );
}

/// One line about workspace setup; opens the access and privacy details.
class _SetupSummary extends StatelessWidget {
  final bool ready, checking, open;

  /// Null while something needs fixing: the details then stay open.
  final VoidCallback? onToggle;
  const _SetupSummary(
      {required this.ready,
      required this.checking,
      required this.open,
      required this.onToggle});

  @override
  Widget build(BuildContext context) {
    final color = checking
        ? AppTheme.secondaryTextColor
        : ready
            ? AppTheme.successColor
            : AppTheme.warningColor;
    final text = checking
        ? 'Checking your workspace setup…'
        : ready
            ? 'Workspace ready · spreadsheet private'
            : 'Workspace setup needs attention';
    return Material(
      color: color.withValues(alpha: .07),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onToggle,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(children: [
            checking
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child:
                        CircularProgressIndicator(strokeWidth: 2, color: color))
                : Icon(
                    ready ? Icons.verified_user_outlined : Icons.error_outline,
                    size: 20,
                    color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(text,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: ready || checking ? AppTheme.textColor : color)),
            ),
            if (onToggle != null)
              Text(open ? 'Hide' : 'Details',
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.secondaryColor)),
          ]),
        ),
      ),
    );
  }
}

/// One employee: who, their role, when they were last active.
/// Tapping opens the role sheet; less common actions are in the menu.
class _MemberTile extends StatelessWidget {
  final Map<String, dynamic> member;
  final String name;
  final DateTime? lastSeen;
  final bool busy;
  final VoidCallback onEdit, onShare, onRemove, onResetPassword;
  final VoidCallback? onCopied;
  const _MemberTile({
    required this.member,
    required this.name,
    required this.lastSeen,
    required this.busy,
    required this.onEdit,
    required this.onShare,
    required this.onRemove,
    required this.onResetPassword,
    this.onCopied,
  });

  @override
  Widget build(BuildContext context) {
    final email = '${member['email']}';
    final pending = member['employee_id'] == null;
    final granted = (member['permissions'] as List? ?? const []).cast<String>();
    final role = _roleFor(granted.toSet());
    final access = role?.description ??
        granted.map((key) => employeePermissions[key] ?? key).join(' · ');
    final status = pending
        ? 'Invitation not accepted yet'
        : lastSeen == null
            ? 'No activity yet'
            : 'Active ${_ago(lastSeen!)}';
    return InkWell(
      onTap: busy ? null : onEdit,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 4, 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Stack(clipBehavior: Clip.none, children: [
            _Avatar(name, muted: pending),
            Positioned(
              right: -1,
              bottom: -1,
              child: Container(
                width: 13,
                height: 13,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                  color:
                      pending ? AppTheme.warningColor : AppTheme.successColor,
                ),
              ),
            ),
          ]),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontWeight: FontWeight.w700, fontSize: 15)),
                if (name != email)
                  Text(email,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 13, color: AppTheme.secondaryTextColor)),
                const SizedBox(height: 6),
                Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _Pill(role?.name ?? 'Custom',
                          color: AppTheme.secondaryColor,
                          icon: role?.icon ?? Icons.tune),
                      Text(status,
                          style: TextStyle(
                              fontSize: 12,
                              color: pending
                                  ? const Color(0xFFB7791F)
                                  : AppTheme.secondaryTextColor)),
                    ]),
                const SizedBox(height: 6),
                Text(access,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 13, color: AppTheme.textColor)),
                if (member['temp_password'] is String) ...[
                  const SizedBox(height: 8),
                  _TempPassword(
                      password: member['temp_password'] as String,
                      compact: true,
                      onCopied: onCopied),
                  const SizedBox(height: 4),
                  const Text(
                      'Share this with them. They must change it at first '
                      'sign-in, then it disappears from here.',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.secondaryTextColor)),
                ] else if (member['account_created'] == true) ...[
                  const SizedBox(height: 6),
                  const Row(children: [
                    Icon(Icons.verified_user_outlined,
                        size: 14, color: AppTheme.successColor),
                    SizedBox(width: 4),
                    Expanded(
                      child: Text('Has set their own password',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.successColor)),
                    ),
                  ]),
                ],
                if (pending) ...[
                  const SizedBox(height: 6),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact),
                    onPressed: busy ? null : onShare,
                    icon: const Icon(Icons.send_outlined, size: 16),
                    label: const Text('Send invitation again'),
                  ),
                ],
              ],
            ),
          ),
          PopupMenuButton<String>(
            enabled: !busy,
            tooltip: 'More',
            onSelected: (choice) => switch (choice) {
              'edit' => onEdit(),
              'share' => onShare(),
              'password' => onResetPassword(),
              _ => onRemove(),
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'edit',
                child: ListTile(
                    leading: Icon(Icons.tune),
                    title: Text('Change role & access')),
              ),
              if (pending)
                const PopupMenuItem(
                  value: 'share',
                  child: ListTile(
                      leading: Icon(Icons.send_outlined),
                      title: Text('Send invitation again')),
                ),
              const PopupMenuItem(
                value: 'password',
                child: ListTile(
                    leading: Icon(Icons.key_outlined),
                    title: Text('Reset temporary password')),
              ),
              const PopupMenuItem(
                value: 'remove',
                child: ListTile(
                    leading: Icon(Icons.person_remove_outlined,
                        color: AppTheme.errorColor),
                    title: Text('Remove access',
                        style: TextStyle(color: AppTheme.errorColor))),
              ),
            ],
          ),
        ]),
      ),
    );
  }
}

class _EmptyTeam extends StatelessWidget {
  final VoidCallback? onInvite;
  const _EmptyTeam({required this.onInvite});

  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            const Icon(Icons.groups_outlined,
                size: 48, color: AppTheme.secondaryTextColor),
            const SizedBox(height: 12),
            const Text('No one on your team yet',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const SizedBox(height: 4),
            const Text(
                'Invite a caretaker, rent collector or manager. You choose '
                'exactly what they can do.',
                textAlign: TextAlign.center,
                style: TextStyle(color: AppTheme.secondaryTextColor)),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: onInvite,
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text('Invite your first employee'),
            ),
          ]),
        ),
      );
}

/// Recent employee actions, grouped by day, with a filter per person.
class _Activity extends StatefulWidget {
  final List<Map<String, dynamic>> entries;
  final String Function(Object?) nameOf;
  final String? filter;
  final ValueChanged<String?> onFilter;
  const _Activity({
    required this.entries,
    required this.nameOf,
    required this.filter,
    required this.onFilter,
  });

  @override
  State<_Activity> createState() => _ActivityState();
}

class _ActivityState extends State<_Activity> {
  static const _page = 15;
  int _limit = _page;

  static DateTime _localTime(Map<String, dynamic> entry) =>
      DateTime.parse('${entry['completed_at']}').toLocal();

  @override
  Widget build(BuildContext context) {
    final entries = widget.entries;
    final nameOf = widget.nameOf;
    final filter = widget.filter;
    final people = {for (final e in entries) '${e['employee_email']}'};
    final matching = entries
        .where((e) => filter == null || e['employee_email'] == filter)
        .toList();
    final shown = matching.take(_limit).toList();
    final days = <String, List<Map<String, dynamic>>>{};
    for (final entry in shown) {
      final day = DateFormat('yyyy-MM-dd').format(_localTime(entry));
      days.putIfAbsent(day, () => []).add(entry);
    }
    final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final yesterday = DateFormat('yyyy-MM-dd')
        .format(DateTime.now().subtract(const Duration(days: 1)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _SectionTitle('Recent activity'),
        const SizedBox(height: 8),
        if (people.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              ChoiceChip(
                label: const Text('Everyone'),
                selected: filter == null,
                onSelected: (_) {
                  setState(() => _limit = _page);
                  widget.onFilter(null);
                },
              ),
              for (final email in people) ...[
                const SizedBox(width: 6),
                ChoiceChip(
                  label: Text(nameOf(email)),
                  selected: filter == email,
                  onSelected: (_) {
                    setState(() => _limit = _page);
                    widget.onFilter(email);
                  },
                ),
              ],
            ]),
          ),
        if (shown.isEmpty)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(top: 4),
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 16),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _line),
            ),
            child: const Column(children: [
              Icon(Icons.history, color: AppTheme.secondaryTextColor),
              SizedBox(height: 8),
              Text('Nothing yet. Actions your team takes appear here.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppTheme.secondaryTextColor)),
            ]),
          ),
        for (final day in days.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 6),
            child: Text(
                day.key == today
                    ? 'Today'
                    : day.key == yesterday
                        ? 'Yesterday'
                        : DateFormat('EEEE, d MMM')
                            .format(DateTime.parse(day.key)),
                style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    color: AppTheme.secondaryTextColor)),
          ),
          _Group(children: [
            for (final entry in day.value)
              ListTile(
                leading: CircleAvatar(
                  radius: 18,
                  backgroundColor:
                      _actionColor(entry['action']).withValues(alpha: .12),
                  child: Icon(_actionIcon(entry['action']),
                      size: 18, color: _actionColor(entry['action'])),
                ),
                title: Text.rich(TextSpan(children: [
                  TextSpan(
                      text: nameOf(entry['employee_email']),
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  TextSpan(text: ' ${_actionLabel(entry)}'),
                ])),
                subtitle: _details(entry).isEmpty
                    ? null
                    : Text(_details(entry),
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                trailing: Text(DateFormat('h:mm a').format(_localTime(entry)),
                    style: const TextStyle(
                        fontSize: 12, color: AppTheme.secondaryTextColor)),
              ),
          ]),
        ],
        if (matching.length > shown.length)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Center(
              child: TextButton(
                onPressed: () => setState(() => _limit += _page),
                child:
                    Text('Show more (${matching.length - shown.length} older)'),
              ),
            ),
          ),
      ],
    );
  }

  static String _actionLabel(Map<String, dynamic> entry) =>
      switch (entry['action']) {
        'collect' => 'collected rent',
        'void_payment' => 'voided a payment',
        'book' => 'made a booking',
        'check_in' => 'checked in a tenant',
        'check_out' => 'checked out a tenant',
        'assign_bed' => 'moved a tenant to another bed',
        'edit_tenant' => 'edited tenant details',
        'add_expense' => 'added an expense',
        _ => 'updated the workspace',
      };

  static String _details(Map<String, dynamic> entry) {
    final details = Map<String, dynamic>.from(entry['details'] as Map? ?? {});
    final original = details['original'] is Map
        ? Map<String, dynamic>.from(details['original'] as Map)
        : const <String, dynamic>{};
    String money(Object? value) =>
        AppCurrency.format(num.tryParse('$value') ?? 0);
    return switch (entry['action']) {
      'collect' => [
          money(details['amount']),
          if (details['month'] != null) 'for ${details['month']}',
        ].join(' '),
      'void_payment' => [
          if (original['amount'] != null) money(original['amount']),
          if (details['reason'] != null) '“${details['reason']}”',
        ].join(' · '),
      'book' => [
          if (details['name'] != null) '${details['name']}',
          if (details['date'] != null) 'moving in ${details['date']}',
        ].join(' · '),
      'edit_tenant' => [
          if (original['name'] != null && original['name'] != details['name'])
            '${original['name']} → ${details['name']}',
          if (original['phone'] != null &&
              original['phone'] != details['phone'])
            'Phone ${original['phone']} → ${details['phone']}',
        ].join(' · '),
      'add_expense' => [
          money(details['amount']),
          if (details['type'] != null) '${details['type']}'.toLowerCase(),
          if (details['description'] != null) '${details['description']}',
        ].join(' · '),
      'check_out' when details['date'] != null => 'on ${details['date']}',
      _ => '',
    };
  }

  static IconData _actionIcon(Object? action) => switch (action) {
        'collect' => Icons.payments_outlined,
        'void_payment' => Icons.block,
        'book' => Icons.event_available_outlined,
        'check_in' => Icons.login,
        'check_out' => Icons.logout,
        'assign_bed' => Icons.swap_horiz,
        'edit_tenant' => Icons.edit_outlined,
        'add_expense' => Icons.receipt_long_outlined,
        _ => Icons.history,
      };

  static Color _actionColor(Object? action) => switch (action) {
        'collect' => AppTheme.successColor,
        'void_payment' => AppTheme.errorColor,
        'add_expense' => AppTheme.primaryColor,
        _ => AppTheme.secondaryColor,
      };
}

// ---------------------------------------------------------------------------
// Roles and the invite / change-role sheet

/// A ready-made set of permissions, so most invites are two taps.
class _Role {
  final String name, description;
  final IconData icon;
  final Set<String> permissions;
  const _Role(this.name, this.description, this.icon, this.permissions);
}

const _roles = [
  _Role('Viewer', 'Sees rooms, beds and who lives where.',
      Icons.visibility_outlined, {'occupancy'}),
  _Role('Rent collector', 'Collects rent and sees payment history.',
      Icons.payments_outlined, {'collect_rent', 'payment_history'}),
  _Role('Front desk', 'Bookings, check-ins, check-outs and tenant details.',
      Icons.badge_outlined, {'occupancy', 'bookings', 'edit_tenants'}),
  _Role('Manager', 'Everything above plus expenses and voiding payments.',
      Icons.admin_panel_settings_outlined, {
    'occupancy',
    'bookings',
    'collect_rent',
    'payment_history',
    'void_payments',
    'edit_tenants',
    'expenses',
  }),
];

_Role? _roleFor(Set<String> granted) {
  for (final role in _roles) {
    if (role.permissions.length == granted.length &&
        role.permissions.containsAll(granted)) {
      return role;
    }
  }
  return null;
}

IconData _permissionIcon(String key) => switch (key) {
      'occupancy' => Icons.bed_outlined,
      'bookings' => Icons.event_available_outlined,
      'collect_rent' => Icons.payments_outlined,
      'payment_history' => Icons.history,
      'void_payments' => Icons.block,
      'edit_tenants' => Icons.edit_outlined,
      'expenses' => Icons.receipt_long_outlined,
      _ => Icons.check,
    };

class _InviteSheet extends StatefulWidget {
  /// Null for a new invitation; otherwise the employee whose role changes.
  final Map<String, dynamic>? member;
  final String? name;
  const _InviteSheet({this.member, this.name});

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  final _email = TextEditingController();
  final _name = TextEditingController();
  late Set<String> _selected = {
    ...(widget.member?['permissions'] as List? ??
            _roles[1].permissions.toList())
        .cast<String>()
  };
  late bool _custom = _roleFor(_selected) == null;

  bool get _validEmail =>
      RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(_email.text.trim());

  @override
  void dispose() {
    _email.dispose();
    _name.dispose();
    super.dispose();
  }

  void _toggle(String key, bool on) => setState(() {
        if (on) {
          _selected.add(key);
          if (key == 'void_payments') _selected.add('payment_history');
        } else {
          _selected.remove(key);
          if (key == 'payment_history') _selected.remove('void_payments');
        }
      });

  @override
  Widget build(BuildContext context) {
    final inviting = widget.member == null;
    final role = _roleFor(_selected);
    final ready = _selected.isNotEmpty && (!inviting || _validEmail);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * .88),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text(inviting ? 'Invite employee' : 'Change role',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontWeight: FontWeight.w700)),
              if (!inviting)
                Text(widget.name ?? '',
                    style: const TextStyle(color: AppTheme.secondaryTextColor)),
              const SizedBox(height: 16),
              if (inviting) ...[
                TextField(
                  controller: _email,
                  autofocus: true,
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: const [AutofillHints.email],
                  decoration: InputDecoration(
                    labelText: 'Employee email',
                    hintText: 'name@example.com',
                    helperText: 'A Bedspace account with a temporary password '
                        'is created for this email.',
                    prefixIcon: const Icon(Icons.alternate_email),
                    border: const OutlineInputBorder(),
                    errorText: _email.text.trim().isNotEmpty && !_validEmail
                        ? 'Enter a valid email address'
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _name,
                  textCapitalization: TextCapitalization.words,
                  autofillHints: const [AutofillHints.name],
                  decoration: const InputDecoration(
                    labelText: 'Name (optional)',
                    helperText: 'Shown on receipts and in your activity list.',
                    prefixIcon: Icon(Icons.person_outline),
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 20),
              ],
              const Text('Role', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              for (final option in _roles)
                _RoleTile(
                  role: option,
                  selected: !_custom && role == option,
                  onTap: () => setState(() {
                    _custom = false;
                    _selected = {...option.permissions};
                  }),
                ),
              _RoleTile(
                role: const _Role(
                    'Custom', 'Pick exactly what they can do.', Icons.tune, {}),
                selected: _custom || role == null,
                onTap: () => setState(() => _custom = true),
              ),
              AnimatedCrossFade(
                duration: const Duration(milliseconds: 200),
                crossFadeState: _custom || role == null
                    ? CrossFadeState.showSecond
                    : CrossFadeState.showFirst,
                firstChild: const SizedBox(width: double.infinity),
                secondChild: Column(children: [
                  for (final permission in employeePermissions.entries)
                    CheckboxListTile(
                      dense: true,
                      contentPadding: const EdgeInsets.only(left: 8),
                      secondary: Icon(_permissionIcon(permission.key)),
                      title: Text(permission.value),
                      subtitle: permission.key == 'void_payments'
                          ? const Text('Also needs payment history')
                          : null,
                      value: _selected.contains(permission.key),
                      onChanged: (on) => _toggle(permission.key, on == true),
                    ),
                ]),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 14)),
                  onPressed: ready
                      ? () => Navigator.pop(context, {
                            if (inviting)
                              'email': _email.text.trim().toLowerCase(),
                            if (inviting && _name.text.trim().isNotEmpty)
                              'name': _name.text.trim(),
                            'permissions': _selected.toList(),
                          })
                      : null,
                  child: Text(inviting ? 'Send invitation' : 'Save role'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleTile extends StatelessWidget {
  final _Role role;
  final bool selected;
  final VoidCallback onTap;
  const _RoleTile(
      {required this.role, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppTheme.primaryColor : AppTheme.softGrey;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? AppTheme.primaryColor.withValues(alpha: .06)
            : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: color, width: selected ? 1.5 : 1),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(children: [
              Icon(role.icon,
                  color: selected
                      ? AppTheme.primaryColor
                      : AppTheme.secondaryTextColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(role.name,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    Text(role.description,
                        style: const TextStyle(
                            fontSize: 13, color: AppTheme.secondaryTextColor)),
                  ],
                ),
              ),
              Icon(
                  selected
                      ? Icons.radio_button_checked
                      : Icons.radio_button_unchecked,
                  color: selected
                      ? AppTheme.primaryColor
                      : AppTheme.secondaryTextColor),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------

class _Avatar extends StatelessWidget {
  final String name;

  /// Greyed out for invitations not accepted yet.
  final bool muted;
  const _Avatar(this.name, {this.muted = false});

  @override
  Widget build(BuildContext context) {
    final letters = name
        .split(RegExp(r'[\s@._-]+'))
        .where((part) => part.isNotEmpty)
        .take(2)
        .map((part) => part[0].toUpperCase())
        .join();
    final color = muted ? AppTheme.secondaryTextColor : AppTheme.primaryColor;
    return CircleAvatar(
      radius: 22,
      backgroundColor: color.withValues(alpha: .1),
      child: Text(letters.isEmpty ? '?' : letters,
          style: TextStyle(color: color, fontWeight: FontWeight.w700)),
    );
  }
}

class _Pill extends StatelessWidget {
  final String text;
  final Color color;
  final IconData icon;
  const _Pill(this.text, {required this.color, required this.icon});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600, color: color)),
          ),
        ]),
      );
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  const _Notice({required this.icon, required this.color, required this.title});

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: .1),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(title)),
        ]),
      );
}

/// A temporary password in large, easy-to-read type with a copy button.
class _TempPassword extends StatelessWidget {
  final String password;
  final VoidCallback? onCopied;
  final bool compact;
  const _TempPassword(
      {required this.password, this.onCopied, this.compact = false});

  @override
  Widget build(BuildContext context) => Container(
        padding: EdgeInsets.fromLTRB(12, compact ? 4 : 10, 4, compact ? 4 : 10),
        decoration: BoxDecoration(
          color: AppTheme.warningColor.withValues(alpha: .1),
          border:
              Border.all(color: AppTheme.warningColor.withValues(alpha: .4)),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(children: [
          const Icon(Icons.key_outlined, size: 18, color: Color(0xFFB7791F)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!compact)
                  const Text('Temporary password',
                      style: TextStyle(
                          fontSize: 12, color: AppTheme.secondaryTextColor)),
                SelectableText(password,
                    style: TextStyle(
                        fontFamily: 'GeistMono',
                        fontSize: compact ? 14 : 20,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.5)),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy password',
            icon: const Icon(Icons.copy, size: 18),
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: password));
              onCopied?.call();
            },
          ),
        ]),
      );
}

/// How invited employees get in: a temporary password, replaced at once.
class _SignInHint extends StatelessWidget {
  const _SignInHint();

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppTheme.secondaryColor.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(14),
          border:
              Border.all(color: AppTheme.secondaryColor.withValues(alpha: .2)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(children: [
              Icon(Icons.lightbulb_outline,
                  size: 18, color: AppTheme.secondaryColor),
              SizedBox(width: 8),
              Expanded(
                child: Text('How your team signs in',
                    style: TextStyle(fontWeight: FontWeight.w700)),
              ),
            ]),
            const SizedBox(height: 10),
            for (final (number, text) in const [
              (
                '1',
                'Invite them by email. Bedspace creates their account with a '
                    'temporary password, shown on their card below.'
              ),
              (
                '2',
                'Send them the invitation link and the temporary password.'
              ),
              (
                '3',
                'They sign in and must choose their own password straight '
                    'away. The temporary one then stops working.'
              ),
            ])
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(
                      radius: 10,
                      backgroundColor:
                          AppTheme.secondaryColor.withValues(alpha: .15),
                      child: Text(number,
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.secondaryColor)),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: Text(text,
                            style: const TextStyle(fontSize: 13, height: 1.4))),
                  ],
                ),
              ),
            const Text(
                'Already have a Bedspace account? They keep their own password. '
                'Each temporary password is unique, so no one can guess it.',
                style: TextStyle(
                    fontSize: 12, color: AppTheme.secondaryTextColor)),
          ],
        ),
      );
}
