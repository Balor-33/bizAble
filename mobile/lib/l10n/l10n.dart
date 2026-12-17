import 'package:nepali_utils/nepali_utils.dart';

import 'ne.dart';

/// The app's language and calendar, read by [tr] and the formatting in
/// `app/format.dart`. AppState sets them from the owner's preferences and
/// rebuilds the screens when they change.
abstract final class L {
  /// Nepali text and digits when true; English otherwise.
  static bool nepali = false;

  /// Dates and months in Bikram Sambat when true; Gregorian otherwise.
  static bool bs = false;

  static const _digits = ['०', '१', '२', '३', '४', '५', '६', '७', '८', '९'];

  /// "1,250" → "१,२५०" in Nepali; unchanged in English.
  static String digits(String text) {
    if (!nepali) return text;
    final out = StringBuffer();
    for (final unit in text.codeUnits) {
      out.write(unit >= 48 && unit <= 57 ? _digits[unit - 48] : String.fromCharCode(unit));
    }
    return out.toString();
  }

  /// "१२.५" → "12.5": what the owner typed, for parsing.
  static String latin(String text) {
    final out = StringBuffer();
    for (final ch in text.runes) {
      final i = _digits.indexOf(String.fromCharCode(ch));
      out.write(i >= 0 ? '$i' : String.fromCharCode(ch));
    }
    return out.toString();
  }
}

/// [en] in the app's language. `{name}` in the text is filled from [args];
/// numbers in [args] get Nepali digits in Nepali. Text with no Nepali yet
/// stays English.
String tr(String en, [Map<String, Object?> args = const {}]) {
  var text = L.nepali ? (ne[en] ?? en) : en;
  if (args.isNotEmpty) {
    args.forEach((key, value) {
      final shown = value is num ? L.digits('$value') : '${value ?? ''}';
      text = text.replaceAll('{$key}', shown);
    });
  }
  return text;
}

/// English or Nepali by count: `plural(n, 'customer', 'customers')`.
String plural(int count, String one, String many) => tr(count == 1 ? one : many, {'n': count});

/// Nepali calendar names for [NepaliDateTime], used by [BizCalendar].
const bsMonths = [
  'Baishakh', 'Jestha', 'Asar', 'Shrawan', 'Bhadra', 'Ashwin',
  'Kartik', 'Mangsir', 'Poush', 'Magh', 'Falgun', 'Chaitra',
];
const bsMonthsNe = [
  'बैशाख', 'जेठ', 'असार', 'साउन', 'भदौ', 'असोज',
  'कात्तिक', 'मंसिर', 'पुस', 'माघ', 'फागुन', 'चैत',
];

/// Months and days in the calendar the owner chose. A month is named by its
/// first day as an ordinary [DateTime], so sums by date work in both.
abstract final class BizCalendar {
  static NepaliDateTime _bs(DateTime d) => NepaliDateTime.fromDateTime(DateTime(d.year, d.month, d.day));

  /// The first day of the month [d] is in.
  static DateTime monthStart(DateTime d) {
    if (!L.bs) return DateTime(d.year, d.month);
    final n = _bs(d);
    final start = NepaliDateTime(n.year, n.month).toDateTime();
    return DateTime(start.year, start.month, start.day);
  }

  /// The first day of the month [n] months after [d]'s month.
  static DateTime addMonths(DateTime d, int n) {
    if (!L.bs) return DateTime(d.year, d.month + n);
    final b = _bs(d);
    final month = b.month - 1 + n;
    final year = b.year + (month >= 0 ? month ~/ 12 : (month - 11) ~/ 12);
    final start = NepaliDateTime(year, month % 12 + 1).toDateTime();
    return DateTime(start.year, start.month, start.day);
  }

  static int daysInMonth(DateTime d) {
    final start = monthStart(d);
    return (addMonths(start, 1).difference(start).inHours / 24).round();
  }

  /// 1 on the first day of the month.
  static int dayOfMonth(DateTime d) => L.bs ? _bs(d).day : d.day;

  static int year(DateTime d) => L.bs ? _bs(d).year : d.year;

  /// 0–11.
  static int monthIndex(DateTime d) => L.bs ? _bs(d).month - 1 : d.month - 1;
}
