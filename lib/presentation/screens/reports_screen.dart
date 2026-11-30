import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../data/services/period_report.dart';
import '../../data/services/workspace_report_files.dart';
import '../blocs/management/management_bloc.dart';
import '../theme/app_theme.dart';
import '../widgets/error_info.dart';
import '../widgets/page_status.dart';
import '../widgets/workspace_data_tile.dart' show SaveFile, saveFileWithPicker;

const _ink = AppTheme.textColor;
const _muted = AppTheme.secondaryTextColor;
const _line = Color(0xFFEBEBEB);
const _page = Color(0xFFF7F7F7);

enum _Mode { month, quarter, year, custom }

const _modeLabels = {
  _Mode.month: 'Month',
  _Mode.quarter: 'Quarter',
  _Mode.year: 'Year',
  _Mode.custom: 'Dates',
};

const _formatHints = {
  WorkspaceReportFormat.pdf: 'To print or share',
  WorkspaceReportFormat.excel: 'One sheet per section',
  WorkspaceReportFormat.csv: 'For other apps',
  WorkspaceReportFormat.word: 'To edit as a document',
};

final _money = NumberFormat('#,##0');
String _aed(double v) => 'د.إ ${_money.format(v.round())}';

/// Pick a period, see its figures, choose what to include and download.
class ReportsScreen extends StatefulWidget {
  @visibleForTesting
  final SaveFile? save;
  @visibleForTesting
  final DateTime? now;
  const ReportsScreen({super.key, this.save, this.now});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  late final DateTime _today = widget.now ?? DateTime.now();
  _Mode _mode = _Mode.month;
  late int _year = _today.year;
  late int _month = _today.month;
  late int _quarter = (_today.month - 1) ~/ 3 + 1;
  late DateTimeRange _range =
      DateTimeRange(start: DateTime(_today.year, _today.month), end: _today);

  final Set<ReportSection> _sections = {...ReportSection.values};
  WorkspaceReportFormat _format = WorkspaceReportFormat.pdf;
  bool _busy = false;

  // The report is rebuilt only when the data or the period changes.
  ManagementLoaded? _source;
  PeriodReport? _report;

  ReportPeriod get _period => switch (_mode) {
        _Mode.month => ReportPeriod.month(_year, _month),
        _Mode.quarter => ReportPeriod.quarter(_year, _quarter),
        _Mode.year => ReportPeriod.year(_year),
        _Mode.custom => ReportPeriod.range(_range.start, _range.end),
      };

  PeriodReport _reportFor(ManagementLoaded state) {
    final period = _period;
    if (identical(state, _source) && _report?.period == period) return _report!;
    _source = state;
    return _report = PeriodReport.build(
      period: period,
      buildings: state.buildings,
      rooms: state.rooms,
      tenants: state.tenants,
      payments: state.payments,
      expenses: state.expenses,
      bookings: state.bookings,
      now: widget.now,
    );
  }

  /// Moves the period one step back (-1) or forward (+1).
  void _step(int direction) => setState(() {
        switch (_mode) {
          case _Mode.month:
            final m = DateTime(_year, _month + direction);
            _year = m.year;
            _month = m.month;
          case _Mode.quarter:
            final q = (_year * 4 + _quarter - 1) + direction;
            _year = q ~/ 4;
            _quarter = q % 4 + 1;
          case _Mode.year:
            _year += direction;
          case _Mode.custom:
            final days = _range.end.difference(_range.start).inDays + 1;
            _range = DateTimeRange(
                start: _range.start.add(Duration(days: days * direction)),
                end: _range.end.add(Duration(days: days * direction)));
        }
      });

  bool get _canGoForward => switch (_mode) {
        _Mode.month => DateTime(_year, _month + 1)
            .isBefore(DateTime(_today.year + 1, _today.month + 1)),
        _Mode.quarter => _year * 4 + _quarter < _today.year * 4 + 8,
        _Mode.year => _year < _today.year + 1,
        _Mode.custom => _range.end.isBefore(_today),
      };

  void _quick(String key) => setState(() {
        final t = _today;
        switch (key) {
          case 'this-month':
            _mode = _Mode.month;
            _year = t.year;
            _month = t.month;
          case 'last-month':
            final m = DateTime(t.year, t.month - 1);
            _mode = _Mode.month;
            _year = m.year;
            _month = m.month;
          case 'last-3':
            _mode = _Mode.custom;
            _range =
                DateTimeRange(start: DateTime(t.year, t.month - 2), end: t);
          case 'this-year':
            _mode = _Mode.year;
            _year = t.year;
          case 'last-year':
            _mode = _Mode.year;
            _year = t.year - 1;
        }
      });

  Future<void> _pick() async {
    switch (_mode) {
      case _Mode.custom:
        final picked = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2015),
          lastDate: DateTime(_today.year + 2, 12, 31),
          initialDateRange: _range,
          helpText: 'Report dates',
          saveText: 'Use dates',
        );
        if (picked != null) setState(() => _range = picked);
      case _Mode.year:
        final year = await showDialog<int>(
            context: context,
            builder: (_) => _YearPicker(selected: _year, today: _today));
        if (year != null) setState(() => _year = year);
      case _Mode.month:
      case _Mode.quarter:
        final picked = await showDialog<(int, int)>(
          context: context,
          builder: (_) => _PartPicker(
            year: _year,
            selected: _mode == _Mode.month ? _month : _quarter,
            quarters: _mode == _Mode.quarter,
            today: _today,
          ),
        );
        if (picked != null) {
          setState(() {
            _year = picked.$1;
            if (_mode == _Mode.month) {
              _month = picked.$2;
            } else {
              _quarter = picked.$2;
            }
          });
        }
    }
  }

  Future<void> _download(PeriodReport report) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final bytes = await WorkspaceReportFiles.generateTabular(
        report.tablesFor(_sections),
        _format,
        title: report.title,
        subtitle:
            'Generated ${DateFormat('d MMM yyyy, HH:mm').format(report.generatedAt)}',
      );
      final name = 'Bedspace-Report-${report.period.slug}.${_format.extension}';
      final saved = await (widget.save ??
              (n, b) => saveFileWithPicker(n, b, dialogTitle: 'Save report'))(
          name, bytes);
      if (saved) {
        messenger
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(
              content: Text('${_format.label} report downloaded: $name')));
      }
    } catch (error) {
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(
            content: Text(
                'Could not create the report. ${friendlyMessage(error)}')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(backgroundColor: _page, title: const Text('Reports')),
      body: BlocBuilder<ManagementBloc, ManagementState>(
        builder: (context, state) {
          if (state is! ManagementLoaded ||
              (state.isLoading &&
                  state.tenants.isEmpty &&
                  state.rooms.isEmpty)) {
            return const SkeletonDashboard();
          }
          final report = _reportFor(state);
          return Column(children: [
            Expanded(
              child: Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    children: [
                      _periodCard(report.period),
                      _figures(report),
                      _sectionsCard(report),
                      _formatCard(),
                    ],
                  ),
                ),
              ),
            ),
            _downloadBar(report),
          ]);
        },
      ),
    );
  }

  Widget _card(String title, List<Widget> children, {Widget? trailing}) =>
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Row(children: [
              Expanded(
                child: Text(title,
                    style: const TextStyle(
                        color: _muted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600)),
              ),
              if (trailing != null) trailing,
            ]),
          ),
          Material(
            color: Colors.white,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: _line)),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children),
            ),
          ),
        ]),
      );

  Widget _periodCard(ReportPeriod period) {
    final days = period.end.difference(period.start).inDays + 1;
    return _card('Period', [
      SegmentedButton<_Mode>(
        segments: [
          for (final m in _Mode.values)
            ButtonSegment(value: m, label: Text(_modeLabels[m]!)),
        ],
        selected: {_mode},
        showSelectedIcon: false,
        onSelectionChanged: (s) => setState(() => _mode = s.single),
        style: SegmentedButton.styleFrom(
          selectedBackgroundColor: _ink,
          selectedForegroundColor: Colors.white,
          side: const BorderSide(color: _line),
          visualDensity: VisualDensity.compact,
        ),
      ),
      const SizedBox(height: 12),
      Row(children: [
        IconButton(
          tooltip: 'Previous',
          icon: const Icon(CupertinoIcons.chevron_left, size: 20),
          onPressed: () => _step(-1),
        ),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: _pick,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Column(children: [
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Flexible(
                    child: Text(period.label,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: _ink,
                            fontSize: 17,
                            fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 6),
                  const Icon(CupertinoIcons.calendar, size: 16, color: _muted),
                ]),
                const SizedBox(height: 2),
                Text('$days ${days == 1 ? 'day' : 'days'} · tap to change',
                    style: const TextStyle(color: _muted, fontSize: 12)),
              ]),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Next',
          icon: const Icon(CupertinoIcons.chevron_right, size: 20),
          onPressed: _canGoForward ? () => _step(1) : null,
        ),
      ]),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final (key, label) in const [
          ('this-month', 'This month'),
          ('last-month', 'Last month'),
          ('last-3', 'Last 3 months'),
          ('this-year', 'This year'),
          ('last-year', 'Last year'),
        ])
          ActionChip(
            label: Text(label),
            onPressed: () => _quick(key),
            backgroundColor: Colors.white,
            visualDensity: VisualDensity.compact,
            labelStyle: const TextStyle(fontSize: 13, color: _ink),
            shape: const StadiumBorder(),
            side: const BorderSide(color: _line),
          ),
      ]),
    ]);
  }

  Widget _figures(PeriodReport report) {
    final t = report.totals;
    Widget figure(String label, String value, {Color color = _ink}) => Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: _muted, fontSize: 12)),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(value,
                  style: TextStyle(
                      color: color, fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ]),
        );
    return _card('At a glance', [
      Row(children: [
        figure('Rent due', _aed(t.rentDue)),
        figure('Collected', _aed(t.collected), color: AppTheme.successColor),
        figure('Outstanding', _aed(t.outstanding),
            color: t.outstanding > 0 ? AppTheme.errorColor : _ink),
      ]),
      const SizedBox(height: 10),
      ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: LinearProgressIndicator(
          value: t.collectionRate,
          minHeight: 5,
          color: AppTheme.successColor,
          backgroundColor: const Color(0xFFEDEDED),
          semanticsLabel: 'Rent collected',
          semanticsValue: '${(t.collectionRate * 100).round()}%',
        ),
      ),
      const SizedBox(height: 4),
      Text('${(t.collectionRate * 100).toStringAsFixed(0)}% of rent collected',
          style: const TextStyle(color: _muted, fontSize: 12)),
      const Divider(height: 24, color: _line),
      Row(children: [
        figure('Expenses', _aed(t.expenses + t.refunds)),
        figure('Net income', _aed(t.net),
            color: t.net < 0 ? AppTheme.errorColor : AppTheme.secondaryColor),
        figure('Tenants', '${t.tenants}'),
      ]),
      const SizedBox(height: 8),
      Text(
          '${t.moveIns} moved in · ${t.checkOuts} left · '
          '${_aed(t.received)} received in these dates',
          style: const TextStyle(color: _muted, fontSize: 12)),
      if (!report.period.wholeMonths) ...[
        const SizedBox(height: 8),
        const Text(
            'Rent figures cover each whole month these dates touch. Expenses '
            'and payments received count only the chosen dates.',
            style: TextStyle(color: _muted, fontSize: 12, height: 1.4)),
      ],
    ]);
  }

  Widget _sectionsCard(PeriodReport report) {
    final all = _sections.length == ReportSection.values.length;
    return _card(
      'Include',
      [
        for (final s in ReportSection.values)
          CheckboxListTile(
            value: _sections.contains(s),
            onChanged: (on) => setState(() {
              if (on == true) {
                _sections.add(s);
              } else {
                _sections.remove(s);
              }
            }),
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(s.label,
                style:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            subtitle: Text(s.description),
            secondary: s == ReportSection.summary
                ? null
                : Text('${report.tables[s]!.rows.length}',
                    style: const TextStyle(color: _muted, fontSize: 13)),
          ),
      ],
      trailing: TextButton(
        style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                decoration: TextDecoration.none)),
        onPressed: () => setState(() =>
            all ? _sections.clear() : _sections.addAll(ReportSection.values)),
        child: Text(all ? 'Clear all' : 'Select all'),
      ),
    );
  }

  Widget _formatCard() => _card('Format', [
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final f in [
            WorkspaceReportFormat.pdf,
            WorkspaceReportFormat.excel,
            WorkspaceReportFormat.csv,
            WorkspaceReportFormat.word,
          ])
            ChoiceChip(
              label: Text(f.label),
              selected: _format == f,
              onSelected: (_) => setState(() => _format = f),
              selectedColor: _ink,
              backgroundColor: Colors.white,
              showCheckmark: false,
              labelStyle: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _format == f ? Colors.white : _ink),
              shape: const StadiumBorder(),
              side: const BorderSide(color: _line),
            ),
        ]),
        const SizedBox(height: 8),
        Text(_formatHints[_format]!,
            style: const TextStyle(color: _muted, fontSize: 12)),
      ]);

  Widget _downloadBar(PeriodReport report) => Container(
        decoration: const BoxDecoration(
            color: Colors.white, border: Border(top: BorderSide(color: _line))),
        child: SafeArea(
          top: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primaryColor,
                        minimumSize: const Size.fromHeight(50),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12))),
                    onPressed: _busy || _sections.isEmpty
                        ? null
                        : () => _download(report),
                    icon: _busy
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(CupertinoIcons.arrow_down_doc),
                    label: Text(_busy
                        ? 'Preparing ${_format.label}…'
                        : _sections.isEmpty
                            ? 'Choose at least one section'
                            : 'Download ${_format.label} · ${report.period.label}'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
}

/// Choose a month (or quarter) and its year.
class _PartPicker extends StatefulWidget {
  final int year, selected;
  final bool quarters;
  final DateTime today;
  const _PartPicker(
      {required this.year,
      required this.selected,
      required this.quarters,
      required this.today});

  @override
  State<_PartPicker> createState() => _PartPickerState();
}

class _PartPickerState extends State<_PartPicker> {
  late int _year = widget.year;

  @override
  Widget build(BuildContext context) {
    final labels = widget.quarters
        ? const ['Q1', 'Q2', 'Q3', 'Q4']
        : [
            for (var m = 1; m <= 12; m++)
              DateFormat.MMM().format(DateTime(2000, m))
          ];
    return AlertDialog(
      title: Row(children: [
        IconButton(
            tooltip: 'Previous year',
            onPressed: () => setState(() => _year--),
            icon: const Icon(CupertinoIcons.chevron_left, size: 18)),
        Expanded(child: Text('$_year', textAlign: TextAlign.center)),
        IconButton(
            tooltip: 'Next year',
            onPressed: _year < widget.today.year + 1
                ? () => setState(() => _year++)
                : null,
            icon: const Icon(CupertinoIcons.chevron_right, size: 18)),
      ]),
      content: SizedBox(
        width: 300,
        child: GridView.count(
          shrinkWrap: true,
          crossAxisCount: widget.quarters ? 2 : 3,
          childAspectRatio: widget.quarters ? 2.4 : 2,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: [
            for (final (i, label) in labels.indexed)
              () {
                final value = i + 1;
                final selected =
                    _year == widget.year && value == widget.selected;
                return OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    backgroundColor: selected ? _ink : null,
                    foregroundColor: selected ? Colors.white : _ink,
                    side: const BorderSide(color: _line),
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: () => Navigator.pop(context, (_year, value)),
                  child: Text(label),
                );
              }(),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
      ],
    );
  }
}

class _YearPicker extends StatelessWidget {
  final int selected;
  final DateTime today;
  const _YearPicker({required this.selected, required this.today});

  @override
  Widget build(BuildContext context) {
    final years = [for (var y = today.year + 1; y >= 2015; y--) y];
    return AlertDialog(
      title: const Text('Choose a year'),
      contentPadding: const EdgeInsets.symmetric(vertical: 8),
      content: SizedBox(
        width: 280,
        height: 320,
        child: ListView(children: [
          for (final y in years)
            ListTile(
              title: Text('$y'),
              selected: y == selected,
              trailing: y == selected
                  ? const Icon(CupertinoIcons.checkmark, size: 18)
                  : null,
              onTap: () => Navigator.pop(context, y),
            ),
        ]),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
      ],
    );
  }
}
