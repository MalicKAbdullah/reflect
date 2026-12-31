import 'package:core_theme/core_theme.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

/// The day and time of the entry being written, each opening its picker.
class EntryDateRow extends StatelessWidget {
  const EntryDateRow({
    required this.date,
    required this.now,
    required this.onPickDay,
    required this.onPickTime,
    super.key,
  });

  /// Null for an entry that gets the time it is saved.
  final DateTime? date;
  final DateTime now;
  final VoidCallback onPickDay;
  final VoidCallback onPickTime;

  static final DateFormat _day = DateFormat.yMMMEd();
  static final DateFormat _time = DateFormat.jm();

  @override
  Widget build(BuildContext context) {
    final date = this.date;
    return Wrap(
      spacing: AppSpacing.sm,
      runSpacing: AppSpacing.sm,
      children: [
        _DateButton(
          icon: Icons.calendar_today_outlined,
          label: _day.format(date ?? now),
          tooltip: 'Change date',
          onTap: onPickDay,
        ),
        _DateButton(
          icon: Icons.schedule,
          label: date == null ? 'Now' : _time.format(date),
          tooltip: 'Change time',
          onTap: onPickTime,
        ),
      ],
    );
  }
}

class _DateButton extends StatelessWidget {
  const _DateButton({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = SuiteColors.of(context);
    return ActionChip(
      avatar: Icon(icon, size: 18, color: c.accent),
      label: Text(label),
      labelStyle: AppTextStyles.label.copyWith(color: c.textPrimary),
      tooltip: tooltip,
      onPressed: onTap,
    );
  }
}
