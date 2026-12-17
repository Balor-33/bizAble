/// Formatting used across the design: रु amounts with South Asian digit
/// grouping (1,24,600), 12-hour times and one-decimal percentages.
abstract final class Fmt {
  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  static const _monthsLong = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  /// 124600 → "1,24,600".
  static String grouped(int value) {
    final negative = value < 0;
    final digits = value.abs().toString();
    if (digits.length <= 3) return '${negative ? '-' : ''}$digits';
    final last3 = digits.substring(digits.length - 3);
    var rest = digits.substring(0, digits.length - 3);
    final parts = <String>[];
    while (rest.length > 2) {
      parts.insert(0, rest.substring(rest.length - 2));
      rest = rest.substring(0, rest.length - 2);
    }
    if (rest.isNotEmpty) parts.insert(0, rest);
    return '${negative ? '-' : ''}${parts.join(',')},$last3';
  }

  /// 4000 → "रु 4,000".
  static String rs(int value) => 'रु ${grouped(value)}';

  /// Paisa, exact: 99000 → "रु 990", 99050 → "रु 990.50".
  static String paisa(int paisa) {
    final rupees = grouped(paisa ~/ 100);
    final rest = paisa.abs() % 100;
    return rest == 0 ? 'रु $rupees' : 'रु $rupees.${rest.toString().padLeft(2, '0')}';
  }

  /// "2.500" → "2.5", "3.000" → "3".
  static String qty(String text) {
    if (!text.contains('.')) return text;
    final trimmed = text.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.endsWith('.') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  /// "+ रु 4,000" or "− रु 1,250".
  static String signedRs(int value, {required bool positive}) =>
      '${positive ? '+' : '−'} रु ${grouped(value.abs())}';

  /// Spoken form for screen readers, e.g. "4,000 rupees".
  static String spokenRs(int value) => '${grouped(value)} rupees';

  static String time(DateTime t) {
    final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final minute = t.minute.toString().padLeft(2, '0');
    return '$hour:$minute ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  static String month(DateTime t) => _months[t.month - 1];

  static String monthLong(DateTime t) => _monthsLong[t.month - 1];

  static String dayLabel(DateTime day, DateTime today) {
    final d = DateTime(day.year, day.month, day.day);
    final diff = today.difference(d).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return '${_months[d.month - 1]} ${d.day}';
  }

  /// "today at 3:15 PM", "yesterday at 9:02 AM", "Dec 12 at 4:40 PM".
  static String when(DateTime t, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final day = dayLabel(t, DateTime(n.year, n.month, n.day));
    return '${day == 'Today' || day == 'Yesterday' ? day.toLowerCase() : day} at ${time(t)}';
  }

  /// "↑ 12.4%" / "↓ 2.1%"; "—" when there is nothing to compare with.
  static String change(double? percent) {
    if (percent == null) return '—';
    final arrow = percent >= 0 ? '↑' : '↓';
    return '$arrow ${percent.abs().toStringAsFixed(1)}%';
  }

  static String percent(double fraction) => '${(fraction * 100).round()}%';
}
