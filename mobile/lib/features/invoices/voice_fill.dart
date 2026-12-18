import '../../app/speech_input.dart';
import '../../domain/business_metrics.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../l10n/l10n.dart';
import '../assistant/demo_entry_interpreter.dart';
import '../assistant/speech_bridge.dart';

/// How the customer pays for a sale.
enum PaidBy { cash, esewa }

/// What one spoken answer said about the items of a sale.
class HeardItems {
  HeardItems({this.lines = const [], this.problems = const [], this.paidBy, this.choice});

  /// Items that can be sold: in the inventory, in stock, with a quantity and price.
  final List<InvoiceLineDraft> lines;

  /// Items that can't, each with the reason ("Only 3 of Dhaka tote bag in stock.").
  final List<String> problems;
  final PaidBy? paidBy;

  /// Two or more products fit what was said: the app asks which.
  final ChoiceReply? choice;
}

/// Works out the fields of a sale (its items, how it is paid, the customer's name and
/// mobile number, and yes or no) from what the owner said, on the phone. Only the filled
/// form, once the owner says yes, goes to the server: never the words or the recording.
///
/// The items go through the same checks as the Assistant (each one in the inventory, not
/// more than is in stock, never two products guessed for one name), so several items in
/// one sentence are each checked, and what can't be sold is said with the reason.
class SaleFromSpeech {
  SaleFromSpeech({required this.products, required this.metrics});

  final List<Product> products;
  final BusinessMetrics metrics;

  static final _phoneDigits = RegExp(r'(?:\+?977[\s-]*)?((?:\d[\s-]*){9,10})');

  /// The items in [heard]: "दुई वटा बटुवा र एउटा झोला" or "2 coin purses and a tote".
  HeardItems items(Heard heard, {ChoiceReply? answering}) {
    var text = heard.command.replaceAll(_phoneDigits, ' ');
    final paidBy = this.paidBy(heard);
    final brain = AssistantBrain(products: products, metrics: metrics);

    // The owner was asked which of two products: their answer names one.
    if (answering != null) {
      final picked = pick(answering.choices, heard);
      if (picked == null) return HeardItems(choice: answering, paidBy: paidBy);
      return _from(brain.respond(answering.message, product: picked), paidBy);
    }
    // Words that only say it's a bill ("bill to", "invoice") are not items.
    text = text.replaceAll(RegExp(r'\b(?:make an? |make the )?(?:invoice|bill)(?: to| for)?\b', caseSensitive: false), ' ');
    return _from(brain.respond('sold $text'), paidBy);
  }

  HeardItems _from(AssistantReply reply, PaidBy? paidBy) {
    InvoiceLineDraft? line(TransactionDraft d) => d.type == TransactionType.sale &&
            d.productId != null &&
            d.quantity != null &&
            d.unitPrice != null
        ? InvoiceLineDraft(
            productId: d.productId,
            quantity: d.quantity! == d.quantity!.roundToDouble() ? '${d.quantity!.round()}' : '${d.quantity}',
            unit: d.unit ?? 'pcs',
            ratePaisa: d.unitPrice! * 100,
          )
        : null;
    PaidBy? said(TransactionDraft d) => paidBy ?? (d.paymentMethod == 'eSewa' ? PaidBy.esewa : null);
    return switch (reply) {
      DraftReply(:final draft) => line(draft) == null
          ? HeardItems(problems: [tr('Say what you sold, from your inventory.')])
          : HeardItems(lines: [line(draft)!], paidBy: said(draft)),
      ItemsReply(:final drafts, :final problems) => HeardItems(
          lines: [for (final d in drafts) ...[line(d)].nonNulls],
          problems: [for (final p in problems) p.problem!],
          paidBy: drafts.isEmpty ? paidBy : said(drafts.first),
        ),
      ChoiceReply() => HeardItems(choice: reply, paidBy: paidBy),
      TextReply(:final text) => HeardItems(problems: [text], paidBy: paidBy),
    };
  }

  /// The product among [choices] that [heard] names best, or null.
  Product? pick(List<Product> choices, Heard heard) {
    final said = '${heard.command} ${heard.said}'.toLowerCase();
    Product? best;
    var bestScore = 0;
    for (final p in choices) {
      final score = p.name.toLowerCase().split(RegExp(r'\s+')).where((w) => w.length > 2 && said.contains(w)).length;
      if (score > bestScore) {
        best = p;
        bestScore = score;
      } else if (score == bestScore && score > 0) {
        best = null; // Still two equally good: ask again rather than guess.
      }
    }
    // "the first one", "पहिलो": by position.
    if (best == null && bestScore == 0) {
      const first = ['first', 'pahilo', 'पहिलो'], second = ['second', 'dosro', 'दोस्रो'];
      if (first.any(said.contains)) return choices.first;
      if (second.any(said.contains) && choices.length > 1) return choices[1];
    }
    return best;
  }

  /// Cash or eSewa, if the answer says.
  /// However the speech model wrote it: "ई सेवा", "इसेबा", "e-Sewa", "क्यास", "कैश", "नगदमा".
  PaidBy? paidBy(Heard heard) {
    final t = '${heard.command} ${heard.said}'.toLowerCase();
    // Spaces and hyphens out, so "ई सेवा" and "e - sewa" read as one word.
    final joined = t.replaceAll(RegExp(r'[\s\-‐–.]'), '');
    if (RegExp(r'esewa|isewa|esewaa|[इईएए]से[वब]ा|online|अनलाइन|अनलाईन|qr|क्यूआर|मोबाइलबाट|फोनबाट').hasMatch(joined)) {
      return PaidBy.esewa;
    }
    if (RegExp(r'cash|kash|nagad|नगद|क्यास|क्याश|कैश|कैस|केश|क्यास्|हातमा|हातैमा|पैसामा').hasMatch(joined)) {
      return PaidBy.cash;
    }
    return null;
  }

  /// A Nepal mobile number (10 digits from 97 or 98), however it was spoken: "98 41 23 45
  /// 67", "nine eight four one…", or in Nepali digits. Null if there isn't one.
  String? phone(Heard heard) {
    for (final text in [heard.command, normalizeSpokenNumbers(heard.said)]) {
      var digits = text.replaceAll(RegExp(r'\D'), '');
      // Nepal's country code in front: "+977 98…".
      if (digits.startsWith('977') && digits.length >= 13) digits = digits.substring(3);
      final m = RegExp(r'9[78]\d{8}').firstMatch(digits);
      if (m != null) return m.group(0);
    }
    return null;
  }

  /// The customer's name from an answer like "Hari Gurung", "his name is Hari" or "हरि
  /// गुरुङ हो". Kept as it was said (Devanagari stays Devanagari).
  String? name(Heard heard) {
    var t = heard.said
        .replaceAll(RegExp(r'[।.,!?"“”]'), ' ')
        .replaceAll(
          RegExp(r'^\s*(?:(?:the )?(?:customer|his|her|their)(?:’s|'
              r"'s)? name is|name is|it is|it's|this is|का नाम|को नाम|नाम)\s+",
              caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s+(?:हो|हुन्|हुनुहुन्छ|छ|please)\s*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (t.isEmpty || RegExp(r'\d').hasMatch(t) || t.split(' ').length > 4) return null;
    if (RegExp(r'[a-z]').hasMatch(t)) {
      t = t.split(' ').map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');
    }
    return t;
  }

  /// Yes, no, or neither (null).
  static bool? yesNo(Heard heard) {
    final t = ' ${heard.said} ${heard.command} '.toLowerCase().replaceAll(RegExp(r'[।.,!?]'), ' ');
    bool has(List<String> words) => words.any((w) => t.contains(' $w '));
    // "no" first: "होइन" contains "हो".
    if (has(['no', 'nope', 'cancel', 'stop', 'wait', 'change', 'hoina', 'होइन', 'हैन', 'नाइँ', 'नाई', 'पर्दैन', 'रोक', 'रोक्नुहोस्'])) {
      return false;
    }
    if (has(['yes', 'yeah', 'yep', 'ok', 'okay', 'sure', 'save', 'confirm', 'correct', 'right', 'send', 'ho', 'huncha',
        'हो', 'हजुर', 'हुन्छ', 'ठिक', 'ठीक', 'ठिक छ', 'ठीक छ', 'सेभ', 'पठाउनुहोस्', 'गर्नुहोस्'])) {
      return true;
    }
    return null;
  }
}
