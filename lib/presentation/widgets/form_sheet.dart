import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../theme/app_theme.dart';

const _ink = AppTheme.textColor;
const _muted = AppTheme.secondaryTextColor;
const _line = Color(0xFFE6E6E6);

/// Opens [builder] as a create/edit form that slides up from the bottom and
/// stays above the keyboard.
Future<T?> showFormSheet<T>(BuildContext context, WidgetBuilder builder) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: builder,
    );

/// The shared layout for create forms: a header with a close button,
/// scrolling sections, and an action bar pinned to the bottom with the
/// summary, any error, and the main button.
class FormSheet extends StatelessWidget {
  final String title;
  final String? subtitle;
  final List<Widget> children;
  final String actionLabel;
  final VoidCallback? onAction;
  final bool busy;
  final String? busyLabel;
  final String? error;

  /// One line saying what will be created, shown above the button.
  final String? summary;

  /// An optional second, quieter action under the main button, e.g.
  /// "Save and add another".
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  const FormSheet({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
    required this.actionLabel,
    required this.onAction,
    this.busy = false,
    this.busyLabel,
    this.error,
    this.summary,
    this.secondaryLabel,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !busy,
      child: Padding(
        padding:
            EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 600),
            child: Material(
              color: Colors.white,
              shape: const RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.vertical(top: Radius.circular(20))),
              clipBehavior: Clip.antiAlias,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const SizedBox(height: 8),
                Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                        color: const Color(0xFFD9D9D9),
                        borderRadius: BorderRadius.circular(2))),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 8, 12),
                  child: Row(children: [
                    Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(title,
                                style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: _ink)),
                            if (subtitle != null) ...[
                              const SizedBox(height: 2),
                              Text(subtitle!,
                                  style: const TextStyle(
                                      color: _muted, fontSize: 13)),
                            ],
                          ]),
                    ),
                    IconButton(
                        tooltip: 'Close',
                        onPressed: busy ? null : () => Navigator.pop(context),
                        icon: const Icon(CupertinoIcons.xmark, size: 20)),
                  ]),
                ),
                const Divider(height: 1, color: _line),
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: children),
                  ),
                ),
                Container(
                  decoration: const BoxDecoration(
                      border: Border(top: BorderSide(color: _line))),
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
                  child: SafeArea(
                    top: false,
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (error != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Icon(
                                        CupertinoIcons.exclamationmark_circle,
                                        size: 16,
                                        color: AppTheme.errorColor),
                                    const SizedBox(width: 8),
                                    Expanded(
                                        child: Semantics(
                                      liveRegion: true,
                                      child: Text(error!,
                                          style: const TextStyle(
                                              color: AppTheme.errorColor,
                                              fontSize: 13)),
                                    )),
                                  ]),
                            )
                          else if (summary != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Text(summary!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: _muted, fontSize: 13)),
                            ),
                          FilledButton(
                            style: FilledButton.styleFrom(
                                minimumSize: const Size(0, 52),
                                backgroundColor: AppTheme.primaryColor),
                            onPressed: busy ? null : onAction,
                            child: busy
                                ? Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                        const SizedBox.square(
                                            dimension: 16,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2,
                                                color: Colors.white)),
                                        const SizedBox(width: 10),
                                        Text(busyLabel ?? 'Saving…'),
                                      ])
                                : Text(actionLabel),
                          ),
                          if (secondaryLabel != null)
                            TextButton(
                              onPressed: busy ? null : onSecondary,
                              child: Text(secondaryLabel!),
                            ),
                        ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A titled group of fields.
class FormSection extends StatelessWidget {
  final String title;
  final String? hint;
  final List<Widget> children;
  const FormSection(
      {super.key, required this.title, this.hint, required this.children});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title.toUpperCase(),
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  letterSpacing: .4,
                  color: _muted)),
          if (hint != null) ...[
            const SizedBox(height: 4),
            Text(hint!,
                style:
                    const TextStyle(color: _muted, fontSize: 13, height: 1.4)),
          ],
          const SizedBox(height: 12),
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) const SizedBox(height: 12),
            children[i],
          ],
        ]),
      );
}

/// One option in a [ChoiceCards] group.
class ChoiceOption<T> {
  final T value;
  final IconData icon;
  final String label;
  final String description;
  const ChoiceOption(this.value, this.icon, this.label, this.description);
}

/// Picture-card choices, two per row on phones.
class ChoiceCards<T> extends StatelessWidget {
  final List<ChoiceOption<T>> options;
  final T selected;
  final ValueChanged<T>? onChanged;
  const ChoiceCards(
      {super.key,
      required this.options,
      required this.selected,
      required this.onChanged});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final columns = box.maxWidth >= 480 ? 3 : 2;
        final width = (box.maxWidth - (columns - 1) * 10) / columns;
        return Wrap(spacing: 10, runSpacing: 10, children: [
          for (final option in options)
            SizedBox(
              width: width,
              child: Semantics(
                selected: option.value == selected,
                button: true,
                child: InkWell(
                  key: ValueKey('choice-${option.value}'),
                  borderRadius: BorderRadius.circular(12),
                  onTap:
                      onChanged == null ? null : () => onChanged!(option.value),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                        color: option.value == selected
                            ? AppTheme.primaryColor.withValues(alpha: .06)
                            : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                            color: option.value == selected
                                ? AppTheme.primaryColor
                                : _line,
                            width: option.value == selected ? 2 : 1)),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(option.icon,
                              size: 20,
                              color: option.value == selected
                                  ? AppTheme.primaryColor
                                  : _muted),
                          const SizedBox(height: 8),
                          Text(option.label,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, color: _ink)),
                          const SizedBox(height: 2),
                          Text(option.description,
                              style: const TextStyle(
                                  color: _muted, fontSize: 12, height: 1.3)),
                        ]),
                  ),
                ),
              ),
            ),
        ]);
      });
}

/// A whole number chosen with − and + buttons.
class CountStepper extends StatelessWidget {
  final String label;
  final int value;
  final int min;
  final int max;
  final ValueChanged<int>? onChanged;
  const CountStepper(
      {super.key,
      required this.label,
      required this.value,
      this.min = 0,
      this.max = 50,
      required this.onChanged});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.fromLTRB(14, 4, 4, 4),
        decoration: BoxDecoration(
            border: Border.all(color: _line),
            borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Expanded(
              child: Text(label,
                  style: const TextStyle(fontWeight: FontWeight.w500))),
          IconButton(
              tooltip: 'Fewer $label'.toLowerCase(),
              onPressed: onChanged == null || value <= min
                  ? null
                  : () => onChanged!(value - 1),
              icon: const Icon(CupertinoIcons.minus_circle)),
          SizedBox(
              width: 28,
              child: Text('$value',
                  key: ValueKey('count-$label'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700))),
          IconButton(
              tooltip: 'More $label'.toLowerCase(),
              onPressed: onChanged == null || value >= max
                  ? null
                  : () => onChanged!(value + 1),
              icon: const Icon(CupertinoIcons.plus_circle)),
        ]),
      );
}

/// An amount in dirhams.
class MoneyField extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String? helper;
  final bool enabled;
  final ValueChanged<String>? onChanged;
  const MoneyField(
      {super.key,
      required this.controller,
      required this.label,
      this.helper,
      this.enabled = true,
      this.onChanged});

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        enabled: enabled,
        onChanged: onChanged,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [
          FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
        ],
        decoration: InputDecoration(
            labelText: label, prefixText: 'AED ', helperText: helper),
      );
}

/// Parses a dirham amount, or null when empty or invalid.
double? parseMoney(String text) {
  final value = double.tryParse(
      text.trim().replaceAll(',', '').replaceFirst(RegExp(r'^AED\s*'), ''));
  return value == null || !value.isFinite || value < 0 ? null : value;
}

/// "AED 1,250" without decimals when whole. Rounded to fils first, so a
/// prorated 499.9999 (1000 / 30 * 15) shows as "AED 500".
String formatMoney(double value) {
  final fils = (value * 100).round();
  final whole = (fils.abs() ~/ 100)
      .toString()
      .replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  final sign = fils < 0 ? '-' : '';
  final cents = fils.abs() % 100;
  return cents == 0
      ? 'AED $sign$whole'
      : 'AED $sign$whole.${cents.toString().padLeft(2, '0')}';
}

/// Helper text for a monthly discount field: what the tenant pays after it.
String discountHelper(double? rent, String discountText) {
  final discount = parseMoney(discountText) ?? 0;
  if (rent == null || rent <= 0 || discount <= 0) {
    return 'Optional · taken off the rent every month';
  }
  if (discount >= rent) return 'Must be less than the rent';
  return 'They pay ${formatMoney(rent - discount)} a month';
}

/// A date with one-tap shortcuts ("Today", "Yesterday"…) and a calendar for
/// anything else.
class QuickDateField extends StatelessWidget {
  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  /// Day offsets from today offered as chips, e.g. {0: 'Today', -1: 'Yesterday'}.
  final Map<int, String> shortcuts;
  final DateTime firstDate;
  final DateTime lastDate;
  const QuickDateField({
    super.key,
    required this.label,
    required this.value,
    required this.onChanged,
    required this.shortcuts,
    required this.firstDate,
    required this.lastDate,
  });

  @override
  Widget build(BuildContext context) {
    final today = DateUtils.dateOnly(DateTime.now());
    final picked = DateUtils.dateOnly(value);
    final isShortcut = shortcuts.keys.any(
        (days) => DateUtils.isSameDay(today.add(Duration(days: days)), picked));
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label,
          style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w600, color: _ink)),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        for (final MapEntry(key: days, value: name) in shortcuts.entries)
          ChoiceChip(
            label: Text(name),
            selected:
                DateUtils.isSameDay(today.add(Duration(days: days)), picked),
            onSelected: (_) => onChanged(today.add(Duration(days: days))),
          ),
        ActionChip(
          avatar: const Icon(CupertinoIcons.calendar, size: 16),
          label: Text(isShortcut
              ? 'Other date'
              : DateFormat('d MMM yyyy').format(picked)),
          side: isShortcut
              ? null
              : const BorderSide(color: AppTheme.primaryColor),
          onPressed: () async {
            final date = await showDatePicker(
                context: context,
                initialDate:
                    picked.isBefore(firstDate) || picked.isAfter(lastDate)
                        ? today
                        : picked,
                firstDate: firstDate,
                lastDate: lastDate);
            if (date != null) onChanged(DateUtils.dateOnly(date));
          },
        ),
      ]),
    ]);
  }
}
