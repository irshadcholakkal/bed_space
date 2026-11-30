import 'dart:async';
import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../data/services/google_token_store.dart';
import '../../data/services/saas_service.dart';
import '../theme/app_theme.dart';
import 'error_info.dart';

/// Talks to the workspace-backups function. Replaceable in tests.
typedef BackupRequest = Future<Map<String, dynamic>> Function(String action);

/// What the backup service last reported.
@immutable
class BackupStatus {
  final bool enabled;
  final bool running;
  final bool workspaceChanged;
  final DateTime? lastBackupAt;
  final DateTime? nextBackupAt;
  final String? fileId;
  final String? problem;

  const BackupStatus({
    this.enabled = false,
    this.running = false,
    this.workspaceChanged = false,
    this.lastBackupAt,
    this.nextBackupAt,
    this.fileId,
    this.problem,
  });

  factory BackupStatus.fromJson(Map<String, dynamic> json) {
    DateTime? date(String key) => json[key] is String
        ? DateTime.tryParse(json[key] as String)?.toLocal()
        : null;
    return BackupStatus(
      enabled: json['enabled'] == true,
      running: json['running'] == true,
      workspaceChanged: json['workspace_changed'] == true,
      lastBackupAt: date('last_backup_at'),
      nextBackupAt: date('next_backup_at'),
      fileId: json['last_file_id'] as String?,
      problem: json['last_error'] as String?,
    );
  }
}

/// Turns the function's failures into one readable sentence.
String backupErrorMessage(Object error) {
  if (error is FunctionException) {
    var details = error.details;
    if (details is String) {
      try {
        details = jsonDecode(details);
      } catch (_) {}
    }
    if (details is Map && details['error'] is String) {
      return details['error'] as String;
    }
    // Supabase answers NOT_FOUND when the function was never deployed.
    if (error.status == 404 ||
        (details is Map && details['code'] == 'NOT_FOUND') ||
        '$details'.contains('NOT_FOUND')) {
      return 'Automatic backups are not set up on the server yet. '
          'Deploy the workspace-backups function (see docs/SAAS_SETUP.md).';
    }
    // 0: the browser got no readable reply (offline, or the function is
    // missing on the server, whose "not found" reply browsers block).
    if (error.status == 0) {
      return 'Could not reach the backup service. Check your connection. '
          'If it keeps happening, the workspace-backups function is not '
          'deployed on the server yet.';
    }
    return 'The backup service is unavailable right now (error ${error.status}). '
        'Try again shortly.';
  }
  if (error is FormatException) return error.message;
  return friendlyMessage(error);
}

Future<Map<String, dynamic>> _invoke(String action) async {
  final body = <String, dynamic>{'action': action};
  if (action == 'enable' || action == 'backup_now') {
    final owner = SaasService.userId;
    if (owner == null) {
      throw const FormatException('Sign in again, then try once more.');
    }
    // The server uses the Google connection it holds; a token from a recent
    // Google sign-in that has not been handed over yet is sent along.
    final pending = await GoogleTokenStore.readPendingRefreshToken(owner);
    if (pending != null) body['refresh_token'] = pending;
  }
  final response = await SaasService.client.functions
      .invoke('workspace-backups', body: body)
      // A backup copies every tab, so allow it time to finish.
      .timeout(Duration(seconds: action == 'status' ? 30 : 120));
  return Map<String, dynamic>.from(response.data as Map);
}

String _when(BuildContext context, DateTime date) {
  final format = MaterialLocalizations.of(context);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(date.year, date.month, date.day);
  final time = format.formatTimeOfDay(TimeOfDay.fromDateTime(date));
  final difference = day.difference(today).inDays;
  final label = switch (difference) {
    0 => 'today',
    -1 => 'yesterday',
    1 => 'tomorrow',
    _ => format.formatMediumDate(date),
  };
  return '$label at $time';
}

/// Settings row: an on/off switch with the latest backup underneath.
class WorkspaceBackupTile extends StatefulWidget {
  @visibleForTesting
  final BackupRequest? request;
  const WorkspaceBackupTile({super.key, this.request});

  @override
  State<WorkspaceBackupTile> createState() => _WorkspaceBackupTileState();
}

/// How often a running backup is checked, and for how long (10 minutes).
@visibleForTesting
Duration statusCheckInterval = const Duration(seconds: 5);
const maxStatusChecks = 120;

class _WorkspaceBackupTileState extends State<WorkspaceBackupTile> {
  BackupStatus? _status;
  String? _error;
  bool _busy = true;

  BackupRequest get _request => widget.request ?? _invoke;

  @override
  void initState() {
    super.initState();
    _run('status');
  }

  Future<void> _run(String action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      var status = BackupStatus.fromJson(await _request(action));
      // A backup runs on the server in the background: check until it ends.
      for (var checks = 0;
          status.running && mounted && checks < maxStatusChecks;
          checks++) {
        setState(() => _status = status);
        await Future<void>.delayed(statusCheckInterval);
        if (!mounted) return;
        status = BackupStatus.fromJson(await _request('status'));
      }
      if (mounted) setState(() => _status = status);
    } catch (error) {
      if (mounted) setState(() => _error = backupErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _subtitle(BuildContext context) {
    final status = _status;
    if (_busy && status == null) return 'Checking…';
    if (_error != null && status == null) return _error!;
    if (status == null || !status.enabled) {
      return status?.workspaceChanged == true
          ? 'Off since you switched workspace. Turn on to back up this one.'
          : 'Off. Turn on to copy your data to Google Drive every week.';
    }
    if (_busy || status.running) return 'Backing up now…';
    if (status.problem != null) return status.problem!;
    final last = status.lastBackupAt;
    return last == null
        ? 'On. The first backup has not finished yet.'
        : 'Last backup ${_when(context, last)}';
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final enabled = status?.enabled == true;
    final attention = _error != null || (enabled && status?.problem != null);
    return ListTile(
      leading: Icon(
          attention
              ? CupertinoIcons.exclamationmark_triangle
              : Icons.backup_outlined,
          color: attention ? AppTheme.errorColor : null),
      title: const Text('Automatic backups'),
      subtitle: Text(_subtitle(context),
          style:
              attention ? const TextStyle(color: AppTheme.errorColor) : null),
      trailing: Switch.adaptive(
          value: enabled,
          onChanged: _busy || status == null
              ? null
              : (on) => _run(on ? 'enable' : 'disable')),
      onTap: status == null
          ? (_busy ? null : () => _run('status'))
          : () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              showDragHandle: true,
              builder: (_) => _BackupSheet(
                  status: status,
                  error: _error,
                  run: (action) async {
                    await _run(action);
                    return (_status, _error);
                  })),
    );
  }
}

/// Details and actions: what is backed up, when, and a way to back up now.
class _BackupSheet extends StatefulWidget {
  final BackupStatus status;
  final String? error;
  final Future<(BackupStatus?, String?)> Function(String action) run;
  const _BackupSheet(
      {required this.status, required this.error, required this.run});

  @override
  State<_BackupSheet> createState() => _BackupSheetState();
}

class _BackupSheetState extends State<_BackupSheet> {
  late BackupStatus _status = widget.status;
  late String? _error = widget.error;
  bool _busy = false;

  Future<void> _do(String action) async {
    setState(() => _busy = true);
    final (status, error) = await widget.run(action);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _status = status ?? _status;
      _error = error;
    });
  }

  Widget _fact(IconData icon, String label, String value, {Color? color}) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: 18, color: color ?? AppTheme.secondaryTextColor),
          const SizedBox(width: 12),
          SizedBox(
              width: 96,
              child: Text(label,
                  style: const TextStyle(color: AppTheme.secondaryTextColor))),
          Expanded(
              child: Text(value,
                  style: TextStyle(fontWeight: FontWeight.w600, color: color))),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final enabled = status.enabled;
    final running = _busy || status.running;
    final last = status.lastBackupAt;
    final next = status.nextBackupAt;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Automatic backups',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
              'Once a week, Bedspace copies every tab of your workspace into a '
              'spreadsheet named "Backup" in your Google Drive. It runs on our '
              'server, so the app can be closed. Each backup replaces the '
              'previous one; the link stays the same.',
              style:
                  TextStyle(color: AppTheme.secondaryTextColor, height: 1.5)),
          const SizedBox(height: 16),
          SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              title: const Text('Back up every week'),
              value: enabled,
              onChanged:
                  running ? null : (on) => _do(on ? 'enable' : 'disable')),
          const Divider(),
          if (enabled) ...[
            _fact(
                CupertinoIcons.checkmark_circle,
                'Last backup',
                running
                    ? 'Backing up now…'
                    : last == null
                        ? 'Not yet'
                        : _when(context, last)),
            if (next != null && last != null)
              _fact(
                  CupertinoIcons.calendar, 'Next backup', _when(context, next)),
          ],
          if (status.problem != null && enabled && !running)
            _fact(CupertinoIcons.exclamationmark_triangle, 'Problem',
                status.problem!,
                color: AppTheme.errorColor),
          if (_error != null)
            _fact(CupertinoIcons.exclamationmark_triangle, 'Problem', _error!,
                color: AppTheme.errorColor),
          if (running) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(minHeight: 2),
          ],
          const SizedBox(height: 16),
          if (enabled)
            FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: running ? null : () => _do('backup_now'),
                icon: const Icon(CupertinoIcons.cloud_upload, size: 18),
                label: Text(running ? 'Backing up…' : 'Back up now')),
          if (status.fileId != null) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () => launchUrl(Uri.https('docs.google.com',
                    '/spreadsheets/d/${status.fileId}/edit')),
                icon: const Icon(CupertinoIcons.table, size: 18),
                label: const Text('Open Backup spreadsheet')),
          ],
          const SizedBox(height: 12),
          const Text('To restore, use Download and restore data in Settings.',
              style:
                  TextStyle(color: AppTheme.secondaryTextColor, fontSize: 12)),
        ]),
      ),
    );
  }
}
