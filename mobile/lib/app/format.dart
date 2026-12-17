import '../l10n/l10n.dart';

/// Formatting used across the design: रु amounts with South Asian digit
/// grouping (1,24,600), 12-hour times and one-decimal percentages. Dates
/// follow the owner's calendar (Bikram Sambat or Gregorian), and numbers get
/// Nepali digits when the app is in Nepali (see `l10n/l10n.dart`).
abstract final class Fmt {
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];
  static const _monthsLong = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  static const _monthsNe = [
    'जनवरी', 'फेब्रुअरी', 'मार्च', 'अप्रिल', 'मे', 'जुन',
    'जुलाई', 'अगस्ट', 'सेप्टेम्बर', 'अक्टोबर', 'नोभेम्बर', 'डिसेम्बर',
  ];
  // Short Bikram Sambat names, for chart labels.
  static const _bsShort = [
    'Bai', 'Jes', 'Asa', 'Shr', 'Bha', 'Ash', 'Kar', 'Man', 'Pou', 'Mag', 'Fal', 'Cha',
  ];

  /// 124600 → "1,24,600" (Latin digits, for typing and parsing).
  static String groupedLatin(int value) {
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

  /// 124600 → "1,24,600" ("१,२४,६००" in Nepali).
  static String grouped(int value) => L.digits(groupedLatin(value));

  /// A Nepali number as people write it: "+9779841234567" → "9841234567",
  /// "+97714412345" → "014412345". Numbers from abroad stay as they are.
  static String phone(String e164) {
    if (!e164.startsWith('+977')) return L.digits(e164);
    final local = e164.substring(4);
    return L.digits(local.startsWith('9') ? local : '0$local');
  }

  /// 4000 → "रु 4,000".
  static String rs(int value) => 'रु ${grouped(value)}';

  /// Paisa, exact: 99000 → "रु 990", 99050 → "रु 990.50".
  static String paisa(int paisa) {
    final rupees = grouped(paisa ~/ 100);
    final rest = paisa.abs() % 100;
    return rest == 0 ? 'रु $rupees' : 'रु $rupees.${L.digits(rest.toString().padLeft(2, '0'))}';
  }

  /// "2.500" → "2.5", "3.000" → "3", in Latin digits (for text fields).
  static String trimZeros(String text) {
    if (!text.contains('.')) return text;
    final trimmed = text.replaceFirst(RegExp(r'0+$'), '');
    return trimmed.endsWith('.') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  /// "2.500" → "2.5" ("२.५" in Nepali).
  static String qty(String text) => L.digits(trimZeros(text));

  /// A number for reading: 12 → "12" ("१२" in Nepali).
  static String number(num value) => L.digits('$value');

  /// "+ रु 4,000" or "− रु 1,250".
  static String signedRs(int value, {required bool positive}) =>
      '${positive ? '+' : '−'} रु ${grouped(value.abs())}';

  /// Spoken form for screen readers, e.g. "4,000 rupees".
  static String spokenRs(int value) =>
      L.nepali ? '${groupedLatin(value)} रुपैयाँ' : '${groupedLatin(value)} rupees';

  static String time(DateTime t) {
    final hour = t.hour % 12 == 0 ? 12 : t.hour % 12;
    final minute = t.minute.toString().padLeft(2, '0');
    if (L.nepali) {
      final part = t.hour < 12
          ? 'बिहान'
          : t.hour < 17
          ? 'दिउँसो'
          : t.hour < 20
          ? 'बेलुका'
          : 'राति';
      return '$part ${L.digits('$hour:$minute')}';
    }
    return '$hour:$minute ${t.hour < 12 ? 'AM' : 'PM'}';
  }

  /// The month [t] is in, short: "Dec", or "Pou" for Poush in Bikram Sambat.
  static String month(DateTime t) {
    final i = BizCalendar.monthIndex(t);
    if (L.bs) return L.nepali ? bsMonthsNe[i] : _bsShort[i];
    return L.nepali ? _monthsNe[i] : _months[i];
  }

  /// "December", "Poush", "पुस".
  static String monthLong(DateTime t) {
    final i = BizCalendar.monthIndex(t);
    if (L.bs) return L.nepali ? bsMonthsNe[i] : bsMonths[i];
    return L.nepali ? _monthsNe[i] : _monthsLong[i];
  }

  /// "Poush 2" / "Dec 17": a day of this year.
  static String dayMonth(DateTime t) {
    final name = L.bs || L.nepali ? monthLong(t) : _months[t.month - 1];
    return '$name ${L.digits('${BizCalendar.dayOfMonth(t)}')}';
  }

  /// "Poush 2, 2083", "पुस २, २०८३" or "Jan 16, 2027".
  static String date(DateTime t) => '${dayMonth(t)}, ${L.digits('${BizCalendar.year(t)}')}';

  /// "Poush 2083" / "December 2026".
  static String monthYear(DateTime t) => '${monthLong(t)} ${L.digits('${BizCalendar.year(t)}')}';

  static String dayLabel(DateTime day, DateTime today) {
    final d = DateTime(day.year, day.month, day.day);
    final diff = (today.difference(d).inHours / 24).round();
    if (diff == 0) return tr('Today');
    if (diff == 1) return tr('Yesterday');
    return dayMonth(d);
  }

  /// "today at 3:15 PM", "yesterday at 9:02 AM", "Poush 2 at 4:40 PM".
  static String when(DateTime t, [DateTime? now]) {
    final n = now ?? DateTime.now();
    final today = DateTime(n.year, n.month, n.day);
    final d = DateTime(t.year, t.month, t.day);
    final diff = (today.difference(d).inHours / 24).round();
    final at = time(t);
    if (diff == 0) return tr('today at {time}', {'time': at});
    if (diff == 1) return tr('yesterday at {time}', {'time': at});
    return tr('{day} at {time}', {'day': dayMonth(t), 'time': at});
  }

  /// "↑ 12.4%" / "↓ 2.1%"; "—" when there is nothing to compare with.
  static String change(double? percent) {
    if (percent == null) return '—';
    final arrow = percent >= 0 ? '↑' : '↓';
    return '$arrow ${L.digits(percent.abs().toStringAsFixed(1))}%';
  }

  static String percent(double fraction) => '${L.digits('${(fraction * 100).round()}')}%';
}
