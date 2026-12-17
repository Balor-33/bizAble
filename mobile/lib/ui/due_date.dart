import '../app/format.dart';
import '../l10n/l10n.dart';

/// "Pay by Jan 16, 2027" or "Overdue by 5 days".
String dueText(DateTime? dueOn, int overdueDays) {
  if (overdueDays > 0) {
    return plural(overdueDays, 'Overdue by {n} day', 'Overdue by {n} days');
  }
  return dueOn == null ? '' : tr('Pay by {date}', {'date': Fmt.date(dueOn)});
}
