import 'package:material_ui/material_ui.dart';

import '../app/biz_able_theme.dart';
import '../app/format.dart';
import '../l10n/l10n.dart';

DateTime _today() {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}

/// The day a credit invoice should be paid by: quick choices (a week, two
/// weeks, a month) or another day from the calendar.
class DueDateField extends StatelessWidget {
  const DueDateField({super.key, required this.value, required this.onChanged});

  final DateTime value;
  final ValueChanged<DateTime> onChanged;

  static const choices = [7, 15, 30];

  /// A month from today: what the shop gives when nothing is chosen.
  static DateTime get defaultDue => _today().add(const Duration(days: 30));

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final today = _today();
    final days = value.difference(today).inDays;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          tr('Pay by {v1}', {'v1': Fmt.date(value)}),
          style: TextStyle(fontWeight: BizType.bold, fontSize: BizType.body, color: p.text),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final d in choices)
              ChoiceChip(
                label: Text(d == 7 ? tr('In a week') : d == 15 ? tr('In 15 days') : tr('In a month')),
                selected: days == d,
                onSelected: (_) => onChanged(today.add(Duration(days: d))),
              ),
            ChoiceChip(
              label: Text(tr('Another day')),
              selected: !choices.contains(days),
              onSelected: (_) async {
                final picked = await pickDueDate(context, value);
                if (picked != null) onChanged(picked);
              },
            ),
          ],
        ),
      ],
    );
  }
}

/// The calendar, from today up to a year ahead.
Future<DateTime?> pickDueDate(BuildContext context, DateTime current) {
  final today = _today();
  return showDatePicker(
    context: context,
    initialDate: current.isBefore(today) ? today : current,
    firstDate: today,
    lastDate: today.add(const Duration(days: 365)),
    helpText: tr('Pay by'),
  );
}

/// "Pay by Jan 16, 2027" or "Overdue by 5 days".
String dueText(DateTime? dueOn, int overdueDays) {
  if (overdueDays > 0) {
    return plural(overdueDays, 'Overdue by {n} day', 'Overdue by {n} days');
  }
  return dueOn == null ? '' : tr('Pay by {date}', {'date': Fmt.date(dueOn)});
}
