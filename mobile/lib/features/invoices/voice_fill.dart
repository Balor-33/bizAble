import '../../app/speech_input.dart';
import '../../domain/business_metrics.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../../l10n/l10n.dart';
import '../assistant/demo_entry_interpreter.dart';
import '../assistant/speech_bridge.dart';
import 'form_tagger.dart';

/// How the customer pays for a sale.
enum PaidBy { cash, esewa, credit }

/// What a sentence is for.
enum SpokenIntent { sell, buy, expense, stock, question, answer, other, collect, owing, remind, order }

/// One product as the owner said it: to add, to change, or to take off. A null [productId]
/// with nothing [said] means the item being talked about ("make the rate 600").
class SpokenItem {
  const SpokenItem({
    this.productId,
    this.said = '',
    this.quantity,
    this.unit,
    this.rate,
    this.rateIsTotal = false,
    this.remove = false,
  });

  final String? productId;
  final String said;
  final num? quantity;
  final String? unit;

  /// Rupees, each (or for all of them with [rateIsTotal]).
  final num? rate;
  final bool rateIsTotal;
  final bool remove;
}

/// Everything one sentence said about the form, worked out on the phone ([SaleFromSpeech.read]).
class FormSaid {
  FormSaid({
    this.intent = SpokenIntent.other,
    this.items = const [],
    this.problems = const [],
    this.choice,
    this.paidBy,
    this.discountPercent,
    this.discountRupees,
    this.name,
    this.phone,
    this.answer,
    this.amount,
  });

  final SpokenIntent intent;
  final List<SpokenItem> items;

  /// Items that can't be sold, with the reason (the phone's rules only).
  final List<String> problems;

  /// Two or more products fit what was said: the app asks which.
  final ChoiceReply? choice;
  final PaidBy? paidBy;
  final num? discountPercent;
  final num? discountRupees;
  final String? name;
  final String? phone;

  /// Yes (true), no (false) or neither.
  final bool? answer;

  /// Rupees said about no item: "हरिलाई ५०० उधारो", "सीताले ३०० तिरिन्".
  final num? amount;

  /// Goods are named (not only rupees, or a change to the item being talked about).
  bool get namesItems => items.any((i) => i.productId != null || i.said.isNotEmpty);

  /// It says something for the form, beyond yes or no.
  bool get fills =>
      items.isNotEmpty || paidBy != null || discountPercent != null || discountRupees != null || name != null || phone != null;
}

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

  static const _units = r'pcs|pc|piece|pieces|kg|g|gram|grams|l|ml|litre|liter|dozen|packet|pkt|box|bottle|gota|vata|wata';

  /// Everything [heard] says for a sale: items (with quantity, unit and rate, or to take
  /// off), cash or eSewa, a discount, the customer's name and mobile number, and yes or no.
  /// [asked] is what the app had asked; [answering] the products it asked to choose between.
  ///
  /// BizAble's own model ([FormTagger]) marks the words, on the phone; the rules
  /// ([readByRules]) are used before it has loaded, and when it finds nothing they do.
  ///
  /// [buying]: for a purchase: products are found whether or not any are in stock, and
  /// rupees are weighed against the cost price.
  ///
  /// [askedAs]: what was asked, for the model, when it is not one of the questions [askedOf]
  /// knows (a voice form's one-field questions).
  FormSaid read(Heard heard, {String? asked, Asked? askedAs, ChoiceReply? answering, bool buying = false}) {
    final tagger = FormTagger.current;
    if (tagger == null || answering != null) {
      return readByRules(heard, asked: asked, answering: answering, buying: buying);
    }
    final byModel = readByModel(tagger, heard, asked: asked, askedAs: askedAs, buying: buying);
    const aboutCredit = {SpokenIntent.collect, SpokenIntent.owing, SpokenIntent.remind, SpokenIntent.order};
    if (aboutCredit.contains(byModel.intent) && asked == null) return byModel;
    if (byModel.fills || byModel.answer != null || byModel.choice != null || byModel.problems.isNotEmpty) return byModel;
    final byRules = readByRules(heard, asked: asked, buying: buying);
    return byRules.fills || byRules.answer != null ? byRules : byModel;
  }

  /// [q] said in [unit], in the product's own unit ("500 g" of rice counted in kg is 0.5);
  /// null when the two can't be converted.
  static num? inUnit(num q, String? unit, String productUnit) {
    if (unit == null || unit.isEmpty || unit == productUnit) return q;
    const pieces = {'pc', 'pcs', 'piece', 'pieces', 'gota', 'vata', 'wata'};
    if (pieces.contains(unit) && productUnit == 'pcs') return q;
    final f = switch ('$unit>$productUnit') {
      'g>kg' || 'gram>kg' || 'grams>kg' || 'ml>l' => 0.001,
      'kg>g' || 'l>ml' || 'litre>ml' || 'liter>ml' => 1000,
      'litre>l' || 'liter>l' => 1,
      'dozen>pcs' => 12,
      _ => null,
    };
    return f == null ? null : q * f;
  }

  /// What the app's question was, for the model.
  static Asked askedOf(String? asked) => switch (asked) {
        null => Asked.none,
        _ when asked == tr('What did you sell? Say each item and how many.') => Asked.items,
        _ when asked == tr('What is the customer’s name?') => Asked.name,
        _ when asked == tr('What is the customer’s mobile number?') => Asked.phone,
        _ when asked == tr('Is it paid in cash, by eSewa, or on credit?') => Asked.payment,
        _ when RegExp('^${tr('How much did {name} pay?').split('{name}').map(RegExp.escape).join('.+')}\$').hasMatch(asked) =>
          Asked.amount,
        _ when asked.endsWith(tr('Say yes to save, or say what to change.')) => Asked.confirm,
        _ when asked == tr('What should I change? Say the item and the new quantity or rate, the discount, or the payment.') =>
          Asked.change,
        _ when asked == tr('What would you like to do: sell, buy or pay, or check stock?') => Asked.what,
        // Buying stock.
        _ when asked == tr('What did you buy? Say each item, how many, and the price.') => Asked.items,
        _ when asked == tr('What should I change? Say the item and the new quantity or price, or the payment.') => Asked.change,
        _ when RegExp('^${tr('How much did {what} cost, in all?').split('{what}').map(RegExp.escape).join('.+')}\$').hasMatch(asked) =>
          Asked.amount,
        _ => Asked.none,
      };

  late final Set<String> _productWords = productWordsOf(products.map((p) => p.name));

  /// The words [heard] as the model reads them, marked by it ([readByModel] and the
  /// Assistant use this).
  Tagged tag(FormTagger tagger, Heard heard, {String? asked, Asked? askedAs}) => tagger.tag(
        toRomanTranscript((heard.said.trim().isEmpty ? heard.command : heard.said).replaceAll(RegExp('[\u200c\u200d]'), '')),
        asked: askedAs ?? askedOf(asked),
        productWords: _productWords,
      );

  static const _unitNames = {
    'pcs': 'pcs', 'pc': 'pcs', 'piece': 'pcs', 'pieces': 'pcs', 'wata': 'pcs', 'ota': 'pcs', 'gota': 'pcs', 'than': 'pcs',
    'kg': 'kg', 'kilo': 'kg', 'kilos': 'kg', 'keji': 'kg', 'kilogram': 'kg', 'g': 'g', 'gram': 'g', 'grams': 'g',
    'l': 'l', 'liter': 'l', 'litre': 'l', 'liters': 'l', 'litres': 'l', 'litar': 'l', 'ml': 'ml',
    'dozen': 'dozen', 'darjan': 'dozen', 'packet': 'packet', 'packets': 'packet', 'poka': 'packet', 'pyaket': 'packet',
    'box': 'box', 'boxes': 'box', 'bottle': 'bottle', 'bottles': 'bottle', 'botal': 'bottle',
  };

  /// What the model marked in [heard], turned into the form's fields: each item matched to
  /// the inventory (by the assistant's matching, which knows Nepali names and small typos),
  /// with the quantity, unit and rate said nearest to it.
  FormSaid readByModel(FormTagger tagger, Heard heard, {String? asked, Asked? askedAs, bool buying = false}) {
    final t = tag(tagger, heard, asked: asked, askedAs: askedAs);
    final words = [...t.words], tags = [...t.tags];
    num? value(int i) => num.tryParse(words[i]);

    // A mobile number said digit by digit ("नौ आठ चार एक ... छ सात"): one number, even
    // where the model split it. "छ" (six, also "is") is a digit inside it.
    bool digit(int i) => RegExp(r'^\d{1,4}$').hasMatch(words[i]);
    bool six(int i) => const {'chh', 'chha', 'cha'}.contains(words[i]);
    for (var i = 0; i < words.length; i++) {
      if (!digit(i)) continue;
      var j = i, length = 0;
      final run = <int>[];
      bool sixInside(int j) => six(j) && run.isNotEmpty && j + 1 < words.length && (digit(j + 1) || six(j + 1));
      while (j < words.length && (digit(j) || sixInside(j))) {
        length += digit(j) ? words[j].length : 1;
        run.add(j);
        j++;
      }
      // "... पाँच छ" at the very end: the tenth digit.
      if (length == 9 && j < words.length && six(j)) {
        length++;
        run.add(j);
        j++;
      }
      final joined = [for (final k in run) six(k) ? '6' : words[k]].join();
      if (run.length >= 3 && length >= 10 && RegExp(r'^(?:977)?9[78]\d{8}$').hasMatch(joined)) {
        for (final (n, k) in run.indexed) {
          tags[k] = n == 0 ? 'B-PHONE' : 'I-PHONE';
          if (six(k)) words[k] = '6';
        }
      }
      i = j;
    }

    // Product names said the English way in Nepali ("ल्यापटप स्लिभ", "गिफ्ट र्‍यापिङ") that the
    // model left unmarked, next to a marked item or alone: marked as part of the item.
    for (var i = 0; i < words.length; i++) {
      if (tags[i] != 'O' || _soundProduct(words[i]) == null) continue;
      final joins = i > 0 && tags[i - 1].endsWith('ITEM');
      tags[i] = joins ? 'I-ITEM' : 'B-ITEM';
      // "gipht ryaping": the item marked next is the same one.
      if (i + 1 < words.length && tags[i + 1] == 'B-ITEM') tags[i + 1] = 'I-ITEM';
    }

    // Spans: a label and the words it covers.
    final spans = <(String, int, int)>[];
    for (var i = 0; i < tags.length; i++) {
      if (tags[i] == 'O') continue;
      final label = tags[i].substring(2);
      if (tags[i].startsWith('I-') && spans.isNotEmpty && spans.last.$1 == label && spans.last.$3 == i) {
        spans[spans.length - 1] = (label, spans.last.$2, i + 1);
      } else {
        spans.add((label, i, i + 1));
      }
    }
    Iterable<(String, int, int)> all(String label) => spans.where((s) => s.$1 == label);
    String text((String, int, int) s) => words.sublist(s.$2, s.$3).join(' ');

    // Parts of the sentence, between "and", "ra", "ani": a number goes with an item in its own part.
    final part = <int>[];
    var p = 0;
    for (final w in words) {
      if (const {'and', 'ra', 'r', 'ani', 'plus', 'pheri'}.contains(w)) p++;
      part.add(p);
    }
    final itemSpans = all('ITEM').toList();
    int? itemFor(int at, {required bool after}) {
      final same = [for (var k = 0; k < itemSpans.length; k++) if (part[itemSpans[k].$2] == part[at]) k];
      final pool = same.isEmpty ? [for (var k = 0; k < itemSpans.length; k++) k] : same;
      if (pool.isEmpty) return null;
      final later = pool.where((k) => itemSpans[k].$2 > at).toList();
      final earlier = pool.where((k) => itemSpans[k].$3 <= at).toList();
      if (after) return later.isNotEmpty ? later.first : earlier.lastOrNull;
      return earlier.isNotEmpty ? earlier.last : later.firstOrNull;
    }

    // Each item's quantity, unit and money; index -1 is "the item being talked about".
    final qty = <int, num>{}, unit = <int, String>{}, money = <int, (num, String)>{};
    int? lastQtyItem;
    for (final s in spans) {
      final at = s.$2;
      switch (s.$1) {
        case 'QTY':
          final v = value(at);
          if (v == null || v <= 0) break;
          final k = itemFor(at, after: true) ?? -1;
          qty[k] = v;
          lastQtyItem = k;
        case 'UNIT':
          final u = _unitNames[words[at]];
          if (u != null) unit[lastQtyItem ?? itemFor(at, after: false) ?? -1] = u;
        case 'RATE' || 'TOTAL' || 'MONEY':
          final v = value(at);
          if (v == null || v <= 0) break;
          money[itemFor(at, after: false) ?? -1] = (v, s.$1);
      }
    }
    final removing = all('REMOVE').isNotEmpty;
    // "५५० मा" is each or for all: a total only when it is said ("जम्मा", "in all"); else
    // whichever is nearer the usual price.
    final joinedWords = ' ${words.join(' ')} ';
    final totalSaid = RegExp(r' (?:jamma|jammai|total|kul|altogether|sabaiko|sabai ko|in all|for all|for both|dubai ko|dubaiko) ')
        .hasMatch(joinedWords);

    final items = <SpokenItem>[];
    final problems = <String>[];
    ChoiceReply? choice;
    final brain = AssistantBrain(products: products, metrics: metrics);
    SpokenItem item(Product? product, String said, int k) {
      final before = k >= 0 && itemSpans[k].$2 > 0 ? words[itemSpans[k].$2 - 1] : '';
      final q = qty[k] ?? (const {'a', 'an', 'one'}.contains(before) ? 1 : null);
      final m = money[k];
      num? rate;
      var total = false;
      if (m != null) {
        final (v, kind) = m;
        if (kind == 'RATE') {
          rate = v;
        } else if (kind == 'TOTAL' && totalSaid) {
          (rate, total) = (v, q != null && q != 1);
        } else {
          // Rupees said with no "each" or "in total": whichever is nearer the usual price.
          final usual = buying ? (product?.costPrice ?? product?.price) : product?.price;
          total = q != null && q > 1 && usual != null && (v / q - usual).abs() < (v - usual).abs();
          rate = v;
        }
        if (total && q == null) total = false;
      }
      var u = unit[k];
      // Packets, boxes and bottles of a product counted in pieces are pieces.
      if (u != null && product != null && u != product.unit && const {'packet', 'box', 'bottle'}.contains(u) && product.unit == 'pcs') {
        u = 'pcs';
      }
      return SpokenItem(
        productId: product?.id,
        said: product?.name ?? said,
        quantity: removing ? null : q,
        unit: removing || q == null ? null : u,
        rate: removing ? null : rate,
        rateIsTotal: total,
        remove: removing,
      );
    }

    for (var k = 0; k < itemSpans.length; k++) {
      final said = text(itemSpans[k]);
      // "batuwako dar": the ending is not part of the name.
      final bare = said.replaceAllMapped(RegExp(r'\b([a-z]{3,}?)(?:ko|ka|ki|lai|le|bata|ma)\b'), (m) => m.group(1)!);
      // Buying: found even when none are left (a sale of it would be refused).
      String ask(String words) => buying ? 'bought 1 $words for 1' : 'sold 1 $words';
      AssistantReply reply = brain.respond(ask(bare));
      if (reply is! DraftReply && bare != said) reply = brain.respond(ask(said));
      switch (reply) {
        case DraftReply(:final draft) when draft.productId != null:
          items.add(item(products.firstWhere((p) => p.id == draft.productId), said, k));
        // Not one product by its spelling: by how it sounds, when that is one product.
        case ChoiceReply() when _soundProduct(said) == null:
          choice ??= reply;
        default:
          final heardAs = _soundProduct(said);
          items.add(heardAs != null ? item(heardAs, said, k) : item(null, bare, k));
      }
    }
    if (itemSpans.isEmpty && (qty.containsKey(-1) || money.containsKey(-1) || removing)) {
      items.add(item(null, '', -1));
    }

    PaidBy? paid;
    for (final s in spans) {
      if (s.$1 == 'CASH') paid = PaidBy.cash;
      if (s.$1 == 'ESEWA') paid = PaidBy.esewa;
      if (s.$1 == 'CREDIT') paid = PaidBy.credit;
    }
    final pct = all('DPCT').map((s) => value(s.$2)).nonNulls.where((v) => v > 0 && v <= 100).lastOrNull;
    final rs = all('DRS').map((s) => value(s.$2)).nonNulls.where((v) => v > 0).lastOrNull;

    String? mobile;
    final phoneSpans = all('PHONE').toList();
    if (phoneSpans.isNotEmpty) {
      var digits = [for (final s in phoneSpans) text(s)].join().replaceAll(RegExp(r'\D'), '');
      if (digits.startsWith('977') && digits.length >= 13) digits = digits.substring(3);
      mobile = RegExp(r'^9[78]\d{8}$').hasMatch(digits) ? digits : phone(heard);
    }

    // "उनको नाम सीता राई": "his/her", "name", "customer" are not part of it.
    const filler = {'unako', 'uniko', 'usako', 'usko', 'mero', 'his', 'her', 'their', 'name', 'nam', 'naam', 'customer',
        'grahak', 'grahakako', 'grahakko', 'is', 'ho', 'the', 'mr', 'mrs', 'ji'};
    String? named;
    for (final s in all('NAME')) {
      var from = s.$2, to = s.$3;
      while (from < to && filler.contains(words[from])) {
        from++;
      }
      while (to > from && filler.contains(words[to - 1])) {
        to--;
      }
      if (from < to) {
        named = _nameAsSaid(heard, words, from, to);
        if (named != null) break;
      }
    }
    named ??= customerNamed(heard);

    final yes = all('YES').isNotEmpty, no = all('NO').isNotEmpty;
    final fills = items.isNotEmpty || paid != null || pct != null || rs != null || named != null || mobile != null;
    return FormSaid(
      intent: t.intentScore < 0.55 ? SpokenIntent.other : SpokenIntent.values.byName(t.intent),
      items: items,
      problems: problems,
      choice: choice,
      paidBy: paid,
      discountPercent: pct,
      discountRupees: pct == null ? rs : null,
      name: named,
      phone: mobile,
      answer: fills ? null : (no ? false : (yes ? true : null)),
      amount: itemSpans.isEmpty ? money[-1]?.$1 : null,
    );
  }

  /// A word's consonants, as it sounds: "lyapatap" and "laptop" are both "lptp",
  /// "slibh" and "sleeve" "slv", "gipht" and "gift" "gft".
  static String soundKey(String word) {
    var w = word.toLowerCase().replaceAll(RegExp('[^a-z]'), '');
    if (w.startsWith('wr')) w = w.substring(1);
    w = w
        .replaceAll('ph', 'f')
        .replaceAll('bh', 'v')
        .replaceAll('chh', 'c')
        .replaceAll('ch', 'c')
        .replaceAll('sh', 's')
        .replaceAll(RegExp('([tdkg])h'), r'$1')
        .replaceAll('w', 'v')
        .replaceAll('z', 'j')
        .replaceAll('q', 'k')
        .replaceAll('x', 'ks');
    final first = w.isNotEmpty ? w[0] : '';
    final rest = w.length > 1 ? w.substring(1).replaceAll(RegExp('[aeiouy]'), '') : '';
    final key = (RegExp('[aeiouy]').hasMatch(first) ? '' : first) + rest;
    return key.replaceAllMapped(RegExp(r'(.)\1+'), (m) => m.group(1)!);
  }

  late final Map<String, Set<Product>> _bySound = () {
    final map = <String, Set<Product>>{};
    for (final p in products) {
      for (final w in p.name.split(RegExp(r'[\s()/-]+'))) {
        final key = soundKey(w);
        if (key.length >= 3) (map[key] ??= {}).add(p);
      }
    }
    return map;
  }();

  static const _notProducts = {'sold', 'sell', 'bought', 'cash', 'nagad', 'esewa', 'isewa', 'rupees', 'rupaiyan', 'number',
      'nambar', 'bechen', 'kinen', 'becheko', 'kineko', 'paid', 'total', 'jamma', 'customer', 'grahak', 'udharo'};

  /// The one product [said] sounds like, by its words' consonants (at least three of them);
  /// null when none or more than one.
  Product? _soundProduct(String said) {
    final found = <Product, int>{};
    for (final w in said.split(RegExp(r'\s+'))) {
      if (_notProducts.contains(w) || RegExp(r'\d').hasMatch(w)) continue;
      final hits = _bySound[soundKey(w)];
      if (hits == null) continue;
      for (final p in hits) {
        found[p] = (found[p] ?? 0) + 1;
      }
    }
    if (found.isEmpty) return null;
    final best = found.values.reduce((a, b) => a > b ? a : b);
    final top = found.entries.where((e) => e.value == best).toList();
    return top.length == 1 ? top.single.key : null;
  }

  /// The name the model marked (words [from] to [to] of [words]), as it was said: in
  /// Devanagari if it was said so, without "को", "लाई" or "'s" at the end.
  String? _nameAsSaid(Heard heard, List<String> words, int from, int to) {
    final said = heard.said.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final owner = <int>[];
    for (var i = 0; i < said.length; i++) {
      for (final _ in toRomanTranscript(said[i]).split(' ').where((w) => w.isNotEmpty)) {
        owner.add(i);
      }
    }
    final picked = <int>{};
    if (owner.length == words.length) {
      for (var j = from; j < to; j++) {
        picked.add(owner[j]);
      }
    } else {
      for (var j = from; j < to; j++) {
        final i = said.indexWhere((w) => toRomanTranscript(w).toLowerCase().split(' ').contains(words[j]));
        if (i >= 0) picked.add(i);
      }
    }
    if (picked.isEmpty) return null;
    final parts = [for (final i in picked.toList()..sort()) said[i]];
    parts[parts.length - 1] = parts.last
        .replaceAll(RegExp(r'(?<=..)(?:को|लाई|ले)$'), '')
        .replaceAll(RegExp(r"(?:’s|'s)$"), '')
        .replaceAll(RegExp(r'[।.,!?]$'), '');
    return name(Heard(parts.join(' '), parts.join(' ')));
  }

  /// Everything [heard] says for a sale, by the phone's own rules (see [read]).
  FormSaid readByRules(Heard heard, {String? asked, ChoiceReply? answering, bool buying = false}) {
    final command = heard.command;
    final answer = yesNo(heard);
    final paid = paidBy(heard);
    final mobile = phone(heard);
    final (percent, rupees, discountText) = discount(command);
    final askedName = asked != null && asked == tr('What is the customer’s name?');
    final named = askedName && answer == null && mobile == null ? name(heard) : customerNamed(heard);

    // What is left for items: no phone number, discount, bill or change words.
    var text = command.replaceAll(_phoneDigits, ' ');
    if (discountText != null) text = text.replaceFirst(discountText, ' ');
    text = text
        .replaceAll(RegExp(r'\b(?:make an? |make the )?(?:invoice|bill)(?: to| for)?\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'\b(?:esewa|e sewa|i sewa|isewa|cash|nagad|online)\b'), ' ');
    final removing = RegExp(r'\b(?:hatau\w*|remove|delete|chahidaina|chaindaina|take off|nahal\w*)\b').hasMatch(text);
    // "batuwako dar" is "batuwa ko dar": the ending off, so the product is found.
    text = text.replaceAllMapped(RegExp(r'\b([a-z]{3,}?)(ko|ka|ki|lai|bata)\b'), (m) => '${m.group(1)} ${m.group(2)}');
    // "make it", "change": about changing, not part of an item.
    text = text.replaceAll(
        RegExp(r'\b(?:banau\w*|bana|gar(?:a|nus|nuhos|nu)?|change|make it|make|set|hatau\w*|remove|delete)\b'), ' ');

    final items = <SpokenItem>[];
    final problems = <String>[];
    ChoiceReply? choice;
    final brain = AssistantBrain(products: products, metrics: metrics);
    AssistantReply? reply;
    if (answering != null) {
      final picked = pick(answering.choices, heard);
      if (picked == null) {
        choice = answering;
      } else {
        reply = brain.respond(answering.message, product: picked);
      }
    } else if ((!askedName || named == null) && _namesSomething(text)) {
      reply = brain.respond('${buying ? 'bought' : 'sold'} ${removing ? '1 ' : ''}$text');
    }
    final quantitySaid = RegExp('(?<![\\w.])\\d+(?:\\.\\d+)?\\s*(?:$_units)\\b').hasMatch(text);
    final rateSaid = RegExp(r'(?<![\w.])\d+(?:\.\d+)?\s*(?:rs|rupees?|rupe|rupaiy?a+|ma\b|each|per|ko dar|dar)|'
            r'(?:rs\.?|dar|rate|price|@|at|for|per \w+|jamma|total)\s*\d')
        .hasMatch(text);
    SpokenItem item(TransactionDraft d) {
      final p = products.firstWhere((p) => p.id == d.productId);
      return SpokenItem(
        productId: d.productId,
        said: p.name,
        quantity: removing ? null : (quantitySaid || d.quantity != 1 ? d.quantity : null),
        unit: d.unit,
        rate: removing ? null : (rateSaid || d.unitPrice != p.price ? d.unitPrice : null),
        remove: removing,
      );
    }

    bool sale(TransactionDraft d) => (buying ? d.type != TransactionType.sale : d.type == TransactionType.sale) && d.productId != null;
    switch (reply) {
      case DraftReply(:final draft) when sale(draft):
        items.add(item(draft));
      case ItemsReply(:final drafts, problems: final checks):
        items.addAll([for (final d in drafts) if (sale(d)) item(d)]);
        problems.addAll([for (final c in checks) c.problem!]);
      case ChoiceReply():
        choice = reply;
      case TextReply(:final text) when asked == null || asked == tr('What did you sell? Say each item and how many.'):
        // Not a product: said only when items were asked for and nothing else was heard.
        if (paid == null && mobile == null && percent == null && rupees == null && answer == null) problems.add(text);
      default:
        break;
    }

    // "दर ६०० बनाउ", "quantity 3": a change to the item being talked about.
    if (items.isEmpty && choice == null) {
      final rate = RegExp(r'(?:dar|rate|price|mol|mulya)\s*(?:rs\.?\s*)?(\d+(?:\.\d+)?)|(\d+(?:\.\d+)?)\s*(?:ko dar|dar|each)')
          .firstMatch(text);
      final qty = RegExp('(?:quantity|matra|sankhya|qty)\\s*(\\d+(?:\\.\\d+)?)|(?<![\\w.])(\\d+(?:\\.\\d+)?)\\s*($_units)\\b')
          .firstMatch(text);
      if (rate != null || qty != null) {
        problems.clear();
        items.add(SpokenItem(
          rate: rate == null ? null : num.parse(rate.group(1) ?? rate.group(2)!),
          quantity: qty == null ? null : num.parse(qty.group(1) ?? qty.group(2)!),
          unit: qty?.group(3),
        ));
      }
    }

    return FormSaid(
      intent: intentOf(command),
      items: items,
      problems: problems,
      choice: choice,
      paidBy: paid,
      discountPercent: percent,
      discountRupees: rupees,
      name: named,
      phone: mobile,
      answer: items.isEmpty && named == null ? answer : null,
      amount: items.isEmpty ? _amountIn(command) : null,
    );
  }

  /// Rupees in [command] with no product: "500", "rs 500", "500 rupees".
  static num? _amountIn(String command) {
    final m = RegExp(r'(?<![\w.])(\d+(?:\.\d+)?)(?![\w.])').allMatches(command.replaceAll(RegExp(r'9[78]\d{8}'), ' '));
    final v = m.isEmpty ? null : num.tryParse(m.last.group(1)!);
    return v != null && v > 0 ? v : null;
  }

  /// Words left that could name a product (not only "sold", yes, no or filler).
  static bool _namesSomething(String text) {
    const filler = {
      'sold', 'sell', 'bechen', 'beche', 'bechyo', 'bechyan', 'bikri', 'and', 'ra', 'ani', 'pani', 'the', 'a', 'an',
      'ho', 'hoina', 'hoin', 'haina', 'hain', 'nai', 'naai', 'pardaina', 'hunna', 'yes', 'no', 'ok', 'okay', 'sure',
      'hajur', 'thik', 'theek', 'cha', 'chha', 'huncha', 'paid', 'by', 'bata', 'ma', 'le', 'lai', 'yo', 'tyo',
      'pcs', 'rs', 'please', 'garnus', 'gara', 'garnuhos', 'dinus', 'gar', 'banau', 'banaunuhos',
      // Words of a change to the item being talked about: "dar 600", "quantity 3".
      'dar', 'rate', 'price', 'mol', 'mulya', 'quantity', 'qty', 'matra', 'sankhya', 'each', 'ko', 'kg', 'l', 'ml',
      'dozen', 'rupe', 'rupees', 'rupaiya', 'only', 'matrai', 'it', 'to',
    };
    return RegExp(r'[a-z]{2,}').allMatches(text).any((m) => !filler.contains(m.group(0)));
  }

  /// A discount in [command]: "50 pratishat", "5 percent", "50 %" (percent) or "chhut 50 rs",
  /// "5 rupe chhut", "discount 50" (rupees). The words matched, to leave out of the items.
  static (num?, num?, String?) discount(String command) {
    final pct = RegExp(r'(\d+(?:\.\d+)?)\s*(?:%|percent|per cent|pratishat|pratisat|pratishet)(?:\s*(?:discount|chhut|chut|chhoot|off))?')
        .firstMatch(command);
    if (pct != null) {
      final v = num.parse(pct.group(1)!);
      return v > 0 && v <= 100 ? (v, null, pct.group(0)) : (null, null, null);
    }
    const word = r'(?:discount|chhut|chut|chhoot|ghatau\w*|kam gar\w*|off)';
    final rs = RegExp('$word\\s*(?:of\\s*)?(?:rs\\.?\\s*)?(\\d+(?:\\.\\d+)?)(?:\\s*(?:rs|rupees?|rupe|rupaiy?a+))?|'
            '(?:rs\\.?\\s*)?(\\d+(?:\\.\\d+)?)\\s*(?:rs|rupees?|rupe|rupaiy?a+)?\\s*$word')
        .firstMatch(command);
    if (rs == null) return (null, null, null);
    final v = num.parse(rs.group(1) ?? rs.group(2)!);
    return v > 0 ? (null, v, rs.group(0)) : (null, null, null);
  }

  /// A customer named in passing: "ग्राहक हरि गुरुङ", "customer Hari", "हरि गुरुङको लागि".
  String? customerNamed(Heard heard) {
    final m = RegExp(r'(?:ग्राहक(?:को नाम)?|customer(?:’s|' "'" r's)?(?: name)?(?: is)?)\s+([^\d,।.!?]{2,40})', caseSensitive: false)
            .firstMatch(heard.said) ??
        RegExp(r'([^\d,।.!?\s][^\d,।.!?]{1,30})(?:को लागि|लाई बिल)').firstMatch(heard.said);
    if (m == null) return null;
    final words = m
        .group(1)!
        .trim()
        .split(RegExp(r'\s+'))
        .takeWhile((w) => !RegExp(r'^(?:bought|buys|took|takes|paid|pays|ordered|wants|ne|ले|लाई|को|किन्नुभयो|लिनुभयो)$', caseSensitive: false).hasMatch(w))
        .take(3)
        .join(' ');
    return words.isEmpty ? null : name(Heard(words, words));
  }

  /// What a sentence is for, by its words.
  static SpokenIntent intentOf(String command) {
    bool has(String pattern) => RegExp(pattern).hasMatch(command);
    if (has(r'\b(?:remind\w*|reminder|samjha\w*)\b')) return SpokenIntent.remind;
    if (has(r'\b(?:who owes|owes?|udharo kati|kasle kati|kasko udharo|hisab)\b')) return SpokenIntent.owing;
    if (has(r'\b(?:sold|sell|bech\w*|bikri|bill|invoice)\b')) return SpokenIntent.sell;
    if (has(r'\b(?:bought|buy|kin\w*|purchase|kharid\w*)\b')) return SpokenIntent.buy;
    if (has(r'\b(?:order|reorder|magau\w*|magaun\w*)\b')) return SpokenIntent.order;
    // Someone else paid ("tiryo", "tirin", "paid back"): money in. "tiren", "I paid": an expense.
    if (has(r'\b(?:tiryo|tirin|tirnubhayo|tiridiyo|pathayo|pathain|bujhayo|paid back|paid me|paid (?:his|her|their|the) (?:udharo|credit|due|dues|bill)|(?:customer|someone|somebody) paid|received|got \d+ from|paisa aay\w*|payment aay\w*|udharo (?:clear|chukt\w*|tir\w*))\b')) {
      return SpokenIntent.collect;
    }
    if (has(r'\b(?:paid|spent|kharcha|tir\w*|bhada|rent)\b')) return SpokenIntent.expense;
    if (has(r'\b(?:stock|kati|baki|banki|how (?:much|many)|left)\b')) return SpokenIntent.stock;
    if (has(r'\?|\b(?:what|which|ke|kun|profit|nafa)\b')) return SpokenIntent.question;
    return SpokenIntent.other;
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

  /// Cash, eSewa or on credit (उधारो), if the answer says.
  /// However the speech model wrote it: "ई सेवा", "इसेबा", "e-Sewa", "क्यास", "कैश", "नगदमा".
  PaidBy? paidBy(Heard heard) {
    final t = '${heard.command} ${heard.said}'.toLowerCase();
    // Spaces and hyphens out, so "ई सेवा" and "e - sewa" read as one word.
    final joined = t.replaceAll(RegExp(r'[\s\-‐–.]'), '');
    if (RegExp(r'esewa|isewa|esewaa|[इईएए]से[वब]ा|online|अनलाइन|अनलाईन|qr|क्यूआर|मोबाइलबाट|फोनबाट').hasMatch(joined)) {
      return PaidBy.esewa;
    }
    if (RegExp(r'udh?aro|udhar|उधार|credit|क्रेडिट|khatama|खातामा|pachhidine|पछिदिने|bakirakh|बाँकीराख|बाकीराख').hasMatch(joined)) {
      return PaidBy.credit;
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
