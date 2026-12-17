import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// Turns Nepali digits typed on a Nepali keyboard ("१२.५") into the Latin
/// digits the number fields parse ("12.5"). Put it first in a field's
/// `inputFormatters`, before any filter that only allows 0–9.
class LatinDigits extends TextInputFormatter {
  const LatinDigits();

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    final text = L.latin(newValue.text);
    if (text == newValue.text) return newValue;
    // Each Nepali digit is one UTF-16 unit, like its Latin digit, so the
    // selection stays where it was.
    return newValue.copyWith(text: text);
  }
}
