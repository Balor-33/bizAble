import 'package:biz_able_mobile/app/format.dart';
import 'package:biz_able_mobile/l10n/l10n.dart';
import 'package:biz_able_mobile/l10n/ne.dart';
import 'package:biz_able_mobile/ui/latin_digits.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    L.nepali = false;
    L.bs = false;
  });

  test('English stays English, with Latin digits', () {
    expect(tr('Today'), 'Today');
    expect(plural(12, '{n} sale', '{n} sales'), '12 sales');
    expect(Fmt.rs(1250), 'रु 1,250');
  });

  test('Nepali text and digits', () {
    L.nepali = true;
    expect(tr('Today'), 'आज');
    expect(plural(12, '{n} sale', '{n} sales'), '१२ बिक्री');
    expect(Fmt.rs(1250), 'रु १,२५०');
    expect(tr('kg'), 'केजी');
    expect(L.latin('१२.५'), '12.5');
  });

  test('every Nepali text keeps the English placeholders', () {
    final placeholder = RegExp(r'\{\w+\}');
    for (final MapEntry(key: en, value: text) in ne.entries) {
      Set<String> names(String s) => placeholder.allMatches(s).map((m) => m[0]!).toSet();
      expect(names(text), names(en), reason: en);
    }
  });

  test('Bikram Sambat months', () {
    L.bs = true;
    final day = DateTime(2026, 12, 17);
    // 17 December 2026 is 2 Poush 2083; Poush began on 16 December.
    expect(BizCalendar.monthStart(day), DateTime(2026, 12, 16));
    expect(BizCalendar.dayOfMonth(day), 2);
    expect(BizCalendar.year(day), 2083);
    expect(Fmt.monthYear(day), 'Poush 2083');
    L.nepali = true;
    expect(Fmt.monthYear(day), 'पुस २०८३');
  });

  test('Gregorian months when BS is off', () {
    final day = DateTime(2026, 12, 17);
    expect(BizCalendar.monthStart(day), DateTime(2026, 12));
    expect(Fmt.monthYear(day), 'December 2026');
  });

  test('Nepali digits typed into a number field become Latin digits', () {
    const formatter = LatinDigits();
    final typed = formatter.formatEditUpdate(
      TextEditingValue.empty,
      const TextEditingValue(text: '१२.५', selection: TextSelection.collapsed(offset: 4)),
    );
    expect(typed.text, '12.5');
    expect(typed.selection.baseOffset, 4);
  });
}
