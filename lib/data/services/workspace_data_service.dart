import 'dart:async';

import 'google_auth_service.dart';
import 'saas_service.dart';
import 'workspace_recovery.dart';

/// A problem written for people, shown as is.
class WorkspaceDataException implements Exception {
  final String message;
  const WorkspaceDataException(this.message);
  @override
  String toString() => message;
}

/// Reports, recovery files and restores for one workspace spreadsheet.
///
/// Everything runs in the app with the owner's Google access, so it works
/// without any server function being deployed.
class WorkspaceDataService {
  final String sheetId;
  final String? _owner;
  final Future<String?> Function() _token;

  WorkspaceDataService(this.sheetId,
      {String? owner, Future<String?> Function()? token})
      : _owner = owner ?? SaasService.userId,
        _token = token ?? (() => GoogleAuthService().signInSilently());

  String get _account {
    final owner = _owner;
    if (owner == null) {
      throw const WorkspaceDataException(
          'Sign in again to manage workspace data.');
    }
    return owner;
  }

  Future<WorkspaceRecovery> _google() async {
    _account;
    final token = await _token();
    if (token == null || token.isEmpty) {
      throw const WorkspaceDataException(
          'Google access has expired. Reconnect Google in Settings and try again.');
    }
    return WorkspaceRecovery(token);
  }

  /// The live workspace tabs.
  Future<WorkspaceTabs> currentTabs() async =>
      (await _google()).readTabs(sheetId);

  /// The tabs of the weekly Backup spreadsheet made by automatic backups.
  Future<WorkspaceTabs> weeklyBackupTabs() async {
    final google = await _google();
    final backup = await google.findWeeklyBackup(_account);
    if (backup == null) {
      throw const WorkspaceDataException(
          'There is no weekly Backup yet. Turn on Automatic backups, or '
          'restore from a recovery file instead.');
    }
    return google.readTabs(backup);
  }

  /// A recovery file holding [tabs] for this account.
  Map<String, dynamic> recoveryFile(WorkspaceTabs tabs) =>
      WorkspaceRecovery.recoveryFile(_account, tabs);

  /// Reads and checks an uploaded recovery file.
  WorkspaceTabs readRecoveryFile(Object? file) =>
      WorkspaceRecovery.readRecoveryFile(_account, file);

  /// Replaces every workspace tab with [tabs].
  Future<void> replace(WorkspaceTabs tabs) async =>
      (await _google()).replaceTabs(sheetId, tabs);
}
