import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../data/repositories/management_repository.dart';
import '../../data/services/google_sheets_service.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import 'error_info.dart';
import 'page_status.dart';

String _changes(int n) => n == 1 ? '1 change' : '$n changes';

/// A slim line above every page that says what background sync is doing.
/// Hidden when everything is saved to Google Sheets.
class SyncStatusBar extends StatelessWidget {
  final ValueListenable<SyncStatus> status;
  final VoidCallback onRetry;

  /// Signs in to Google again when access cannot be renewed automatically.
  final VoidCallback? onReconnect;
  const SyncStatusBar(
      {super.key,
      required this.status,
      required this.onRetry,
      this.onReconnect});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<SyncStatus>(
        valueListenable: status,
        builder: (context, status, _) {
          // Retrying cannot fix Google access that needs a fresh sign-in.
          final error = status.error;
          final reconnect = onReconnect != null &&
              status.phase == SyncPhase.failed &&
              error is GoogleConnectionError &&
              error.needsReconnect;
          final (icon, text, tone, action) = switch (status) {
            SyncStatus(phase: SyncPhase.failed, :final error?) => (
                describeError(error).icon,
                'Sync paused: ${describeError(error).title}. '
                    '${status.pending > 0 ? '${_changes(status.pending)} saved on this device.' : ''}',
                AppTheme.errorColor,
                true,
              ),
            SyncStatus(phase: SyncPhase.offline, :final pending)
                when pending > 0 =>
              (
                CupertinoIcons.wifi_slash,
                '${_changes(pending)} saved on this device. They will sync when you are online.',
                const Color(0xFF8A6D1F),
                false,
              ),
            SyncStatus(phase: SyncPhase.syncing, :final pending)
                when pending > 0 =>
              (
                CupertinoIcons.arrow_2_circlepath,
                'Syncing ${_changes(pending)} to Google Sheets…',
                AppTheme.secondaryTextColor,
                false,
              ),
            SyncStatus(:final setAside) when setAside > 0 => (
                CupertinoIcons.exclamationmark_triangle,
                '${_changes(setAside)} could not be saved to Google Sheets and '
                    '${setAside == 1 ? 'was' : 'were'} set aside on this device.',
                const Color(0xFF8A6D1F),
                false,
              ),
            _ => (null, '', AppTheme.secondaryTextColor, false),
          };
          return AnimatedSize(
            duration: const Duration(milliseconds: 200),
            alignment: Alignment.topCenter,
            child: icon == null
                ? const SizedBox(width: double.infinity)
                : Material(
                    color: tone.withValues(alpha: .08),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
                        child: Row(children: [
                          Icon(icon, size: 16, color: tone),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(text.trim(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: tone))),
                          if (action)
                            TextButton(
                                key: const ValueKey('sync-action'),
                                style: TextButton.styleFrom(
                                    foregroundColor: tone,
                                    visualDensity: VisualDensity.compact,
                                    textStyle: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        decoration: TextDecoration.none)),
                                onPressed: reconnect ? onReconnect : onRetry,
                                child: Text(reconnect ? 'Reconnect' : 'Retry')),
                        ]),
                      ),
                    ),
                  ),
          );
        },
      );
}

/// Shows a readable message whenever a workspace action fails, on any page.
class ManagementErrorListener extends StatelessWidget {
  final Widget child;
  const ManagementErrorListener({super.key, required this.child});
  @override
  Widget build(BuildContext context) =>
      BlocListener<ManagementBloc, ManagementState>(
        listenWhen: (previous, current) =>
            current is ManagementLoaded &&
            current.error != null &&
            (previous is! ManagementLoaded || previous.error != current.error),
        listener: (context, state) =>
            showErrorSnackBar(context, (state as ManagementLoaded).error),
        child: child,
      );
}
