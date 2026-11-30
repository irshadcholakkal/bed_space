import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/repositories/management_repository.dart';
import '../../data/services/workspace_data_service.dart';
import '../../data/services/workspace_recovery.dart';
import '../../data/services/workspace_report.dart';
import '../../data/services/workspace_report_files.dart';
import '../theme/app_theme.dart';
import 'error_info.dart';

/// Saves bytes as a file the person keeps. Replaceable in tests.
typedef SaveFile = Future<bool> Function(String fileName, Uint8List bytes);

/// Lets the person choose a recovery file. Replaceable in tests.
typedef PickFile = Future<(String name, Uint8List bytes)?> Function();

/// Saves through the system dialog; the browser downloads straight away.
Future<bool> saveFileWithPicker(String fileName, Uint8List bytes,
    {String dialogTitle = 'Save workspace data'}) async {
  final path = await FilePicker.platform
      .saveFile(dialogTitle: dialogTitle, fileName: fileName, bytes: bytes);
  // The browser downloads directly and returns no path.
  return kIsWeb || path != null;
}

Future<(String, Uint8List)?> _pickWithPicker() async {
  final selection = await FilePicker.platform.pickFiles(
      type: FileType.custom, allowedExtensions: ['json'], withData: true);
  final file = selection?.files.single;
  if (file == null) return null;
  if (file.bytes == null) {
    throw const WorkspaceDataException('That file could not be read.');
  }
  return (file.name, file.bytes!);
}

/// One readable sentence for anything that goes wrong here.
String workspaceDataError(Object error) => switch (error) {
      WorkspaceDataException(:final message) => message,
      RecoveryException(:final message) => message,
      FormatException() => 'Choose a Bedspace recovery file (.json).',
      _ => friendlyMessage(error),
    };

class WorkspaceDataTile extends StatelessWidget {
  final String sheetId;
  @visibleForTesting
  final WorkspaceDataService? service;
  @visibleForTesting
  final SaveFile? save;
  @visibleForTesting
  final PickFile? pick;
  const WorkspaceDataTile(
      {super.key, required this.sheetId, this.service, this.save, this.pick});

  @override
  Widget build(BuildContext context) => ListTile(
        leading: const Icon(Icons.folder_open_outlined),
        title: const Text('Download and restore data'),
        subtitle: const Text('Reports, recovery files and restore'),
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          showDragHandle: true,
          isDismissible: false,
          builder: (_) => WorkspaceDataSheet(
            service: service ?? WorkspaceDataService(sheetId),
            repository: context.read<ManagementRepository>(),
            save: save ?? saveFileWithPicker,
            pick: pick ?? _pickWithPicker,
          ),
        ),
      );
}

@visibleForTesting
class WorkspaceDataSheet extends StatefulWidget {
  final WorkspaceDataService service;
  final ManagementRepository repository;
  final SaveFile save;
  final PickFile pick;
  const WorkspaceDataSheet(
      {super.key,
      required this.service,
      required this.repository,
      required this.save,
      required this.pick});

  @override
  State<WorkspaceDataSheet> createState() => _WorkspaceDataSheetState();
}

class _WorkspaceDataSheetState extends State<WorkspaceDataSheet> {
  /// What is happening right now, e.g. "Preparing PDF…". Null when idle.
  String? _working;
  String? _result;
  bool _failed = false;

  bool get _busy => _working != null;

  Future<void> _work(String label, Future<String?> Function() action) async {
    setState(() {
      _working = label;
      _result = null;
    });
    try {
      final done = await action();
      if (mounted) {
        setState(() {
          _result = done;
          _failed = false;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _result = workspaceDataError(error);
          _failed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _working = null);
    }
  }

  String _fileName(String name, String extension) =>
      'Bedspace-$name-${DateFormat('yyyy-MM-dd').format(DateTime.now())}.$extension';

  Future<String?> _downloadReport(WorkspaceReportFormat format) async {
    final tabs = await widget.service.currentTabs();
    final bytes = await WorkspaceReportFiles.generate(
        workspaceReport(Map<String, dynamic>.from(tabs)), format);
    final saved =
        await widget.save(_fileName('Report', format.extension), bytes);
    return saved ? '${format.label} report downloaded.' : null;
  }

  Future<String?> _downloadRecovery() async {
    final tabs = await widget.service.currentTabs();
    final file = widget.service.recoveryFile(tabs);
    final saved = await widget.save(_fileName('Recovery', 'json'),
        Uint8List.fromList(utf8.encode(jsonEncode(file))));
    return saved ? 'Recovery file downloaded. Keep it somewhere safe.' : null;
  }

  Future<String?> _restoreFromFile() async {
    final picked = await widget.pick();
    if (picked == null) return null;
    final (name, bytes) = picked;
    final tabs =
        widget.service.readRecoveryFile(jsonDecode(utf8.decode(bytes)));
    return _restore(tabs, name);
  }

  Future<String?> _restoreFromBackup() async =>
      _restore(await widget.service.weeklyBackupTabs(), 'Weekly Backup');

  Future<String?> _restore(WorkspaceTabs incoming, String source) async {
    final now = WorkspaceRecovery.counts(await widget.service.currentTabs());
    final after = WorkspaceRecovery.counts(incoming);
    if (!mounted) return null;
    final accepted = await showDialog<bool>(
        context: context,
        builder: (context) =>
            _ConfirmRestore(source: source, now: now, after: after));
    if (accepted != true || !mounted) return null;
    setState(() => _working = 'Restoring your workspace…');
    final refreshed = await widget.repository
        .restoreWorkspace(() => widget.service.replace(incoming));
    return refreshed
        ? 'Workspace restored from $source.'
        : 'Restored in Google Sheets. This device will refresh when it can sync.';
  }

  Widget _heading(String text) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 4),
        child: Text(text,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: .3,
                color: AppTheme.secondaryTextColor)),
      );

  Widget _action(
          IconData icon, String title, String subtitle, VoidCallback onTap) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(CupertinoIcons.chevron_right, size: 16),
        enabled: !_busy,
        onTap: onTap,
      );

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_busy,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Download and restore data',
                      style: Theme.of(context).textTheme.titleLarge),
                  _heading('DOWNLOAD A REPORT'),
                  const Text(
                      'A readable copy of buildings, rooms, tenants, payments, '
                      'expenses and bookings.',
                      style: TextStyle(color: AppTheme.secondaryTextColor)),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final format in WorkspaceReportFormat.values)
                      OutlinedButton(
                          style: OutlinedButton.styleFrom(
                              minimumSize: const Size(72, 44)),
                          onPressed: _busy
                              ? null
                              : () => _work('Preparing ${format.label} report…',
                                  () => _downloadReport(format)),
                          child: Text(format.label)),
                  ]),
                  _heading('KEEP A COPY'),
                  _action(
                      CupertinoIcons.arrow_down_doc,
                      'Download recovery file',
                      'A complete copy (.json) you can restore later.',
                      () =>
                          _work('Reading your workspace…', _downloadRecovery)),
                  _heading('RESTORE'),
                  const Text(
                      'Restoring replaces all current workspace data. You will '
                      'see what changes before anything is replaced.',
                      style: TextStyle(color: AppTheme.secondaryTextColor)),
                  _action(
                      CupertinoIcons.arrow_counterclockwise,
                      'From the weekly Backup',
                      'The spreadsheet made by Automatic backups.',
                      () => _work(
                          'Reading the weekly Backup…', _restoreFromBackup)),
                  _action(
                      CupertinoIcons.doc_text,
                      'From a recovery file',
                      'A .json file you downloaded earlier.',
                      () => _work('Checking the file…', _restoreFromFile)),
                  const SizedBox(height: 8),
                  if (_busy) ...[
                    Text(_working!,
                        style: const TextStyle(
                            color: AppTheme.secondaryTextColor)),
                    const SizedBox(height: 8),
                    const LinearProgressIndicator(minHeight: 2),
                  ] else if (_result != null)
                    Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                              _failed
                                  ? CupertinoIcons.exclamationmark_triangle
                                  : CupertinoIcons.checkmark_circle,
                              size: 18,
                              color: _failed
                                  ? AppTheme.errorColor
                                  : AppTheme.secondaryColor),
                          const SizedBox(width: 8),
                          Expanded(
                              child: Text(_result!,
                                  style: TextStyle(
                                      color: _failed
                                          ? AppTheme.errorColor
                                          : AppTheme.textColor))),
                        ]),
                  const SizedBox(height: 12),
                  TextButton(
                      onPressed: _busy ? null : () => Navigator.pop(context),
                      child: const Text('Close')),
                ]),
          ),
        ),
      );
}

/// Shows record counts now and after the restore, side by side.
class _ConfirmRestore extends StatelessWidget {
  final String source;
  final Map<String, int> now;
  final Map<String, int> after;
  const _ConfirmRestore(
      {required this.source, required this.now, required this.after});

  @override
  Widget build(BuildContext context) {
    const muted = TextStyle(color: AppTheme.secondaryTextColor, fontSize: 12);
    return AlertDialog(
      title: const Text('Replace workspace data?'),
      content: SingleChildScrollView(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Restoring from $source.'),
              const SizedBox(height: 8),
              const Text(
                  'Everything added after this copy was made will be removed. '
                  'Ask anyone using the workspace to stop editing until it '
                  'finishes.'),
              const SizedBox(height: 16),
              Table(
                columnWidths: const {
                  0: FlexColumnWidth(),
                  1: IntrinsicColumnWidth(),
                  2: IntrinsicColumnWidth(),
                },
                children: [
                  const TableRow(children: [
                    SizedBox(),
                    Padding(
                        padding: EdgeInsets.only(left: 16),
                        child: Text('Now', style: muted)),
                    Padding(
                        padding: EdgeInsets.only(left: 16),
                        child: Text('After', style: muted)),
                  ]),
                  for (final tab in WorkspaceRecovery.tabNames)
                    TableRow(children: [
                      Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(tab)),
                      Padding(
                          padding: const EdgeInsets.only(left: 16, top: 3),
                          child: Text('${now[tab] ?? 0}',
                              textAlign: TextAlign.end)),
                      Padding(
                          padding: const EdgeInsets.only(left: 16, top: 3),
                          child: Text('${after[tab] ?? 0}',
                              textAlign: TextAlign.end,
                              style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: (after[tab] ?? 0) < (now[tab] ?? 0)
                                      ? AppTheme.errorColor
                                      : null))),
                    ]),
                ],
              ),
            ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel')),
        FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppTheme.errorColor),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Replace data')),
      ],
    );
  }
}
