import '../../l10n/l10n.dart';
import '../../app/format.dart';
import '../../domain/business_metrics.dart';
import '../../domain/business_transaction.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../invoices/form_tagger.dart' show nepaliGoods;

/// What the assistant answers: a message, or a record to check and save.
sealed class AssistantReply {
  const AssistantReply();
}

class TextReply extends AssistantReply {
  const TextReply(this.text, {this.asks = false});
  final String text;

  /// A question for something the record still needs ("How much rice did you buy?"): the
  /// answer, added to the message, completes it.
  final bool asks;
}

class DraftReply extends AssistantReply {
  const DraftReply(this.draft);
  final TransactionDraft draft;
}

/// A question back to the owner: which of these products they meant. Picking one answers
/// [message] again with that product.
class ChoiceReply extends AssistantReply {
  const ChoiceReply(this.text, this.choices, this.message);
  final String text;
  final List<Product> choices;
  final String message;
}

/// One item of a sentence that named several ("sold 2 kg rice and 3 wai wai"): either a
/// record ready to check, or why it can't be one.
class ItemCheck {
  const ItemCheck(this.said, {this.draft, this.problem}) : assert((draft == null) != (problem == null));

  /// The part of the sentence this item came from.
  final String said;
  final TransactionDraft? draft;
  final String? problem;

  bool get ok => draft != null;
}

/// Several items in one sentence, each checked on its own. Only the items that are fine
/// can be recorded; the others say what is wrong. [note] flags a total that doesn't add up.
class ItemsReply extends AssistantReply {
  const ItemsReply(this.type, this.items, {this.note});
  final TransactionType type;
  final List<ItemCheck> items;
  final String? note;

  List<TransactionDraft> get drafts => [for (final i in items) if (i.draft != null) i.draft!];
  List<ItemCheck> get problems => [for (final i in items) if (!i.ok) i];
}

/// The BizAble assistant's understanding of typed (or spoken) messages.
///
/// It runs on the phone with rules, not a language model: it records sales,
/// purchases and expenses, and answers questions about stock, prices and
/// money. A sale is only ever of a product in the inventory, and never more
/// than is in stock. What it can't do (delete or change records, change prices,
/// send messages...) it says so and points to the screen that can, instead of
/// guessing. It reads the words on the phone: only a record the owner confirms (its
/// type, product, quantity, price and payment) goes to the BizAble server. (With online
/// voice on, a recording goes to ElevenLabs first, only to be turned into text.)
class AssistantBrain {
  AssistantBrain({required this.products, required this.metrics});

  final List<Product> products;
  final BusinessMetrics metrics;

  /// The answer to [message]. [product] is the one the owner picked after being asked.
  AssistantReply respond(String message, {Product? product}) {
    final text = _normalize(message);
    if (text.isEmpty) return TextReply(tr('Tell me what you sold or bought, or ask about your stock.'));

    if (product == null) {
      final cannot = _cannot(text);
      if (cannot != null) return TextReply(cannot);
    }

    // "How much did I sell today?" is a question, not a sale to record.
    final kind = _isQuestion(text, message) && product == null ? null : _kind(text);
    if (kind != null) return _record(kind, text, message, product);

    // "How much did I sell today?", "what did I spend this month?": money over a period.
    if (_has(text, [..._sellWords, 'sales', 'spend', 'spent', 'earn', 'earned', 'made', 'profit']) &&
        !_has(text, ['price', 'cost', 'rate', 'best', 'top', 'most'])) {
      if (_has(text, ['week'])) return _period(tr('This week'), metrics.thisWeek);
      if (_has(text, ['month'])) return _period(tr('This month'), metrics.monthToDate);
      return _period(tr('Today'), metrics.todayTotals);
    }
    if (_has(text, ['order', 'reorder', 'restock', 'buy more', 'should i buy'])) return _whatToOrder();
    if (_has(text, ['low', 'running out', 'finishing', 'sakiyo', 'sakdai'])) return _lowStock();
    if (_has(text, ['best', 'top', 'most sold', 'selling most', 'popular'])) return _bestSeller();
    final askedAll = _matches(text);
    final asked = askedAll.firstOrNull;
    // "how much rice do I have" with two kinds of rice: answer for both.
    if (askedAll.length > 1 && !_has(text, ['price', 'cost', 'rate', 'how much is', 'kati ho', 'margin', 'profit on'])) {
      return TextReply(askedAll.map((m) => (_stockOf(m.$1) as TextReply).text).join(' '));
    }
    if (asked != null && _has(text, ['price', 'cost', 'rate', 'how much is', 'kati ho', 'margin', 'profit on'])) {
      return _price(asked.$1);
    }
    if (asked != null) return _stockOf(asked.$1);
    if (_has(text, ['stock', 'inventory', 'have left', 'how much', 'how many', 'kati cha'])) return _allStock();
    if (_has(text, ['week'])) return _period(tr('This week'), metrics.thisWeek);
    if (_has(text, ['month'])) return _period(tr('This month'), metrics.monthToDate);
    if (_has(text, ['today', 'summary', 'aaja', 'profit', 'sales', 'earn', 'made'])) {
      return _period(tr('Today'), metrics.todayTotals);
    }
    return TextReply('${tr('I can’t help with that.')} ${_help()}');
  }

  // ---- What it can't do ----

  static bool _isQuestion(String text, String message) =>
      message.contains('?') ||
      RegExp(r'^(how|what|which|when|why|who|did|do|does|is|are|can|kati|ke|kun|kina)\b').hasMatch(text);

  /// Requests the assistant can't carry out, answered honestly with where to do them.
  /// Null when the message is something it can handle.
  String? _cannot(String text) {
    if (_has(text, ['delete', 'remove', 'undo', 'erase', 'cancel the', 'cancel my', 'cancel that', 'hatau', 'mettau'])) {
      return tr('I can’t delete or undo records. Open Sales & Purchases, tap the record, and change it there.');
    }
    if (_has(text, ['edit', 'change', 'update', 'correct', 'set the price', 'new price', 'increase the price', 'reduce the price'])) {
      return tr('I can’t change saved records or prices. Change a record in Sales & Purchases, and a price in Inventory.');
    }
    if (_has(text, ['add product', 'add a product', 'new product', 'add item', 'add an item', 'create product'])) {
      return tr('I can’t add products. Add them in Inventory with the Add button.');
    }
    if (_has(text, ['send', 'remind', 'message', 'sms', 'whatsapp', 'email', 'call', 'notify'])) {
      return tr('I can’t send messages. Send invoices from Invoices, and reminders from Who owes you.');
    }
    if (_has(text, ['who owes', 'owes me', 'owe me', 'udharo', 'baki', 'credit', 'due from', 'unpaid'])) {
      return _kind(text) == TransactionType.sale
          ? tr('I can’t record a sale on credit. Use Sell on Home and choose eSewa: the customer gets an invoice to pay later.')
          : tr('I can’t look up who owes you yet. Open Profile, then Who owes you.');
    }
    if (_has(text, ['dealer', 'supplier', 'wholesaler']) && _has(text, _payWords)) {
      return tr('To pay a dealer, open Profile, then Bills from dealers, so their bill is marked paid.');
    }
    if (_has(text, ['invoice', 'bill to', 'make a bill', 'make bill'])) {
      return tr('I can’t make invoices for a customer. Use Sell on Home, and choose eSewa to send them one.');
    }
    if (_has(text, ['vat', 'tax', 'loan', 'bank', 'transfer', 'withdraw', 'deposit', 'salary slip'])) {
      return tr('I can’t help with taxes, loans or bank transfers. I only record sales, purchases and expenses, and answer questions about your stock and money.');
    }
    return null;
  }

  // ---- Recording ----

  static const _sellWords = ['sold', 'sell', 'sale of', 'beche', 'bechyo', 'bechye', 'bikri'];
  static const _buyWords = ['bought', 'buy', 'purchased', 'purchase', 'kineko', 'kine', 'kinyo', 'restocked', 'got'];
  static const _payWords = ['spent', 'paid', 'pay', 'kharcha', 'tireko', 'tiryo'];

  TransactionType? _kind(String text) {
    if (_has(text, _sellWords)) return TransactionType.sale;
    if (_has(text, _buyWords) || _has(text, _payWords)) return TransactionType.expense;
    return null;
  }

  AssistantReply _record(TransactionType type, String text, String message, Product? picked) {
    if (picked == null) {
      final several = _several(type, text);
      if (several != null) return several;
    }
    final List<(Product, int)> matches = picked != null ? [(picked, text.length)] : _matches(text);
    final found = matches.length == 1 ? matches.first : null;
    final amount = _amount(text, found?.$2);
    final money = _money(text, found?.$2);

    // Two products fit equally well ("rice" with Basmati and Jeera Masino): ask, never guess.
    if (matches.length > 1) {
      final said = _saidName(text);
      return ChoiceReply(
        tr('Which {name} was it?', {'name': said.isEmpty ? tr('product') : said}),
        [for (final m in matches) m.$1],
        message,
      );
    }

    if (type == TransactionType.sale) {
      if (found == null) {
        if (products.isEmpty) {
          return TextReply(tr('You have no products yet. Add them in Inventory, then tell me what you sold.'));
        }
        // A name the shop uses that is not the product's name ("noodles" for Wai Wai): let the
        // owner pick it rather than turning the sale away.
        final said = _saidName(text);
        final picks = _byPopularity().take(6).toList();
        final more = products.length > picks.length;
        return ChoiceReply(
          [
            said.isEmpty
                ? tr('Which product did you sell?')
                : tr('I don’t have “{name}” in your inventory. Which product was it?', {'name': said}),
            if (more) tr('These are your best sellers. If it is another one, say its name as it is in Inventory.'),
          ].join(' '),
          picks,
          message,
        );
      }
      final p = found.$1;
      final quantity = amount == null ? 1 : _toUnit(amount, p.unit);
      if (quantity == null) {
        return TextReply(tr('{name} is counted in {unit}. Say the amount in {unit}, such as “{example}”.',
            {'name': p.name, 'unit': tr(p.unit), 'example': '2 ${p.unit}'}), asks: true);
      }
      if (p.tracksStock && quantity > p.stock) {
        return TextReply(
          p.stock <= 0
              ? tr('You have no {name} left in stock, so I can’t record that sale.', {'name': p.name})
              : tr('You only have {stock} of {name}, so you can’t sell {amount}.',
                  {'stock': p.stockLabel, 'name': p.name, 'amount': p.amountLabel(quantity)}),
        );
      }
      final each = _unitPrice(money, quantity, p.price, text) ?? p.price;
      return DraftReply(TransactionDraft(
        type: TransactionType.sale,
        description: '${p.amountLabel(quantity)} × ${p.name}',
        category: 'Sale',
        amount: (quantity * each).round(),
        quantity: quantity,
        unit: p.unit,
        unitPrice: each,
        paymentMethod: _method(text),
        productId: p.id,
      ));
    }

    // A purchase of a product puts it into stock.
    if (found != null && !_has(text, _payWords.where((w) => w != 'paid').toList())) {
      final p = found.$1;
      final quantity = amount == null ? null : _toUnit(amount, p.unit);
      if (quantity == null) {
        return TextReply(tr('How much {name} did you buy? Say it in {unit}, such as “{example}”.',
            {'name': p.name, 'unit': tr(p.unit), 'example': 'bought 10 ${p.unit} ${p.name} for 1200'}), asks: true);
      }
      final each = _unitPrice(money, quantity, p.costPrice, text) ?? p.costPrice;
      if (each == null) {
        return TextReply(tr('What did you pay for the {amount} of {name}? Say it like “{example}”.', {
          'amount': p.amountLabel(quantity),
          'name': p.name,
          'example': 'bought ${Fmt.trimZeros('$quantity')} ${p.unit} ${p.name} for 1200',
        }), asks: true);
      }
      return DraftReply(TransactionDraft(
        type: TransactionType.expense,
        description: '${p.amountLabel(quantity)} × ${p.name}',
        category: 'Stock purchase',
        amount: (quantity * each).round(),
        quantity: quantity,
        unit: p.unit,
        unitPrice: each,
        paymentMethod: _method(text),
        productId: p.id,
      ));
    }

    // Anything else is an expense: "spent 500 on transport".
    final total = money?.$1 ?? num.tryParse(RegExp(r'\d+(?:\.\d+)?').firstMatch(text)?.group(0) ?? '');
    if (total == null) {
      return TextReply(tr('How much was it? Say it like “spent 500 on transport” or “paid 15000 for rent”.'), asks: true);
    }
    final what = _expenseWhat(text);
    if (what.isEmpty) return TextReply(tr('What was it for? Say it like “spent 500 on transport”.'), asks: true);
    return DraftReply(TransactionDraft(
      type: TransactionType.expense,
      description: _sentence(what),
      category: _expenseCategory(what),
      amount: total.round(),
      paymentMethod: _method(text),
    ));
  }

  // ---- Several items in one sentence ----

  /// Where one item ends and the next begins: "and", "ra", "ani", "pani", commas, "+".
  static final _itemBreak = RegExp(r'\s*(?:,|;|&|\+|\band\b|\bra\b|\bani\b|\bpani\b|\balso\b|\bthen\b)\s*');

  /// "sold 2 kg rice and 3 wai wai by esewa": each item checked on its own. Null when the
  /// sentence is about one thing, so the one-item answers above handle it.
  ItemsReply? _several(TransactionType type, String text) {
    // A product whose own name has "and" in it ("bread and butter") is one item.
    if (products.any((p) => p.name.toLowerCase().contains(' and ') && text.contains(p.name.toLowerCase()))) return null;
    final parts = text.split(_itemBreak).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (parts.length < 2) return null;

    // A part that names nothing ("by esewa", "for 500 in total") is not an item; its money is
    // a total for everything.
    final items = <String>[];
    num? total;
    for (final part in parts) {
      if (_saidName(part).isEmpty) {
        total ??= _money(part, null)?.$1;
      } else {
        items.add(part);
      }
    }
    if (items.length < 2) return null;

    // "for 500" only after the last item, and no other prices: a total for everything.
    final priced = [for (final i in items) _money(i, null)];
    if (total == null && priced.last != null && !priced.last!.$2 && priced.take(priced.length - 1).every((m) => m == null)) {
      total = priced.last!.$1;
      final last = items.removeLast();
      items.add(last.replaceAll(RegExp(r'\s*(for|at|rs\.?|npr)?\s*\d+(?:\.\d+)?\s*(rs|rupees?|rupaiy?a+)?\s*(ma|ko)?\s*$'), '').trim());
      priced[priced.length - 1] = null;
    }

    final method = _method(text);
    // "spent 500 on transport and 200 on tea": money paid out, not stock bought.
    // ("paid 15000 for rent and 500 for electricity" too, when no item is a product.)
    final expenses = type == TransactionType.expense &&
        !_has(text, _buyWords) &&
        (_has(text, _payWords.where((w) => w != 'paid').toList()) || items.every((i) => _matches(i).isEmpty));
    final checks = <ItemCheck>[];
    final selling = <String, num>{};
    for (var i = 0; i < items.length; i++) {
      checks.add(_item(type, items[i], priced[i], method, selling, expenses: expenses));
    }

    String? note;
    final drafts = [for (final c in checks) if (c.draft != null) c.draft!];
    if (total != null && drafts.isNotEmpty && checks.every((c) => c.ok)) {
      final sum = drafts.fold<int>(0, (a, d) => a + d.amount);
      if (sum != total.round()) {
        note = tr('You said {said} for everything, but the prices add up to {sum}. If a price was different, change it with Edit.',
            {'said': Fmt.rs(total.round()), 'sum': Fmt.rs(sum)});
      }
    }
    return ItemsReply(type, checks, note: note);
  }

  /// One item of a longer sentence. [selling] adds up what is being sold of each product so
  /// far, so two mentions together can't go over the stock.
  ItemCheck _item(TransactionType type, String part, (num, bool)? money, String method, Map<String, num> selling,
      {bool expenses = false}) {
    final said = _saidName(part);
    if (_kind(part) != null && _kind(part) != type) {
      return ItemCheck(part, problem: tr('Say sales and purchases separately.'));
    }
    final matches = expenses ? const <(Product, int)>[] : _matches(part);
    if (matches.length > 1) {
      return ItemCheck(part,
          problem: tr('“{name}” could be {list}. Say which one.', {
            'name': said,
            'list': _list([for (final m in matches) m.$1.name]).replaceAll(tr(' and '), tr(' or ')),
          }));
    }
    final found = matches.firstOrNull;

    if (found == null) {
      // Several expenses in one go: "spent 500 on transport and 200 on tea".
      if (expenses) {
        final what = _expenseWhat(part);
        final amount = money?.$1 ?? num.tryParse(RegExp(r'\d+(?:\.\d+)?').firstMatch(part)?.group(0) ?? '');
        if (amount == null) return ItemCheck(part, problem: tr('Say how much was spent on {what}.', {'what': what.isEmpty ? part : what}));
        if (what.isEmpty) return ItemCheck(part, problem: tr('Say what the {amount} was for.', {'amount': Fmt.rs(amount.round())}));
        return ItemCheck(part,
            draft: TransactionDraft(
              type: TransactionType.expense,
              description: _sentence(what),
              category: _expenseCategory(what),
              amount: amount.round(),
              paymentMethod: method,
            ));
      }
      return ItemCheck(part, problem: tr('“{name}” is not in your inventory.', {'name': said}));
    }

    final p = found.$1;
    final amount = _amount(part, found.$2);
    if (type == TransactionType.sale) {
      final quantity = amount == null ? 1 : _toUnit(amount, p.unit);
      if (quantity == null) {
        return ItemCheck(part, problem: tr('{name} is counted in {unit}.', {'name': p.name, 'unit': tr(p.unit)}));
      }
      final already = selling[p.id] ?? 0;
      if (p.tracksStock && already + quantity > p.stock) {
        return ItemCheck(part,
            problem: p.stock - already <= 0
                ? tr('No {name} left in stock.', {'name': p.name})
                : tr('Only {stock} of {name} in stock.', {'stock': p.amountLabel(p.stock - already), 'name': p.name}));
      }
      selling[p.id] = already + quantity;
      final each = _unitPrice(money, quantity, p.price, part) ?? p.price;
      return ItemCheck(part,
          draft: TransactionDraft(
            type: TransactionType.sale,
            description: '${p.amountLabel(quantity)} × ${p.name}',
            category: 'Sale',
            amount: (quantity * each).round(),
            quantity: quantity,
            unit: p.unit,
            unitPrice: each,
            paymentMethod: method,
            productId: p.id,
          ));
    }

    final quantity = amount == null ? null : _toUnit(amount, p.unit);
    if (quantity == null) {
      return ItemCheck(part, problem: tr('Say how much {name} you bought, in {unit}.', {'name': p.name, 'unit': tr(p.unit)}));
    }
    final each = _unitPrice(money, quantity, p.costPrice, part) ?? p.costPrice;
    if (each == null) {
      return ItemCheck(part, problem: tr('Say what you paid for the {name}.', {'name': p.name}));
    }
    return ItemCheck(part,
        draft: TransactionDraft(
          type: TransactionType.expense,
          description: '${p.amountLabel(quantity)} × ${p.name}',
          category: 'Stock purchase',
          amount: (quantity * each).round(),
          quantity: quantity,
          unit: p.unit,
          unitPrice: each,
          paymentMethod: method,
          productId: p.id,
        ));
  }

  // ---- Questions ----

  AssistantReply _stockOf(Product p) {
    if (!p.tracksStock) {
      return TextReply(tr('{name} is a service, so it has no stock. It sells for {price} {per}.',
          {'name': p.name, 'price': Fmt.rs(p.price), 'per': p.perUnit}));
    }
    final parts = [tr('You have {stock} of {name}.', {'stock': p.stockLabel, 'name': p.name})];
    if (p.isLowStock) {
      parts.add(tr('That is low (you are warned at {amount}).', {'amount': p.amountLabel(p.lowStockThreshold)}));
    }
    if (p.soldLast30Days > 0) {
      parts.add(tr('You sold {amount} in the last 30 days.', {'amount': p.amountLabel(p.soldLast30Days)}));
    }
    if (p.onOrder != null) parts.add(tr('{amount} is on order.', {'amount': p.amountLabel(p.onOrder!)}));
    if (p.suggestedOrder != null) {
      parts.add(tr('I suggest ordering {amount}.', {'amount': p.amountLabel(p.suggestedOrder!)}));
    }
    return TextReply(parts.join(' '));
  }

  AssistantReply _allStock() {
    final stocked = products.where((p) => p.tracksStock).toList();
    if (stocked.isEmpty) return TextReply(tr('You have no stocked products yet. Add them in Inventory.'));
    final low = stocked.where((p) => p.isLowStock).length;
    final lines = [
      for (final p in stocked) '${p.name}: ${p.stockLabel}${p.isLowStock ? ' (${tr('low')})' : ''}',
    ];
    return TextReply('${tr('Your stock: {lines}.', {'lines': lines.join('; ')})} '
        '${low == 0 ? tr('Nothing is low.') : plural(low, '{n} product is low.', '{n} products are low.')}');
  }

  AssistantReply _lowStock() {
    final low = products.where((p) => p.isLowStock).toList();
    if (low.isEmpty) return TextReply(tr('Nothing is running low. Everything is above its warning level.'));
    return TextReply(tr('Running low: {list}. Tap Order on the product to ask your dealer for more.', {
      'list': _list(low.map((p) => '${p.name} (${tr('{stock} left', {'stock': p.stockLabel})})')),
    }));
  }

  AssistantReply _whatToOrder() {
    final picks = products.where((p) => p.suggestedOrder != null || p.isLowStock).toList();
    if (picks.isEmpty) {
      return TextReply(tr('You don’t need to order anything yet. I’ll suggest it when stock runs low.'));
    }
    return TextReply(tr(
      'I suggest ordering {list}. That covers about two weeks of sales. Tap Order on each product in Inventory.',
      {
        'list': _list(picks.map((p) => p.suggestedOrder != null
            ? tr('{amount} of {name}', {'amount': p.amountLabel(p.suggestedOrder!), 'name': p.name})
            : tr('more {name}', {'name': p.name}))),
      },
    ));
  }

  AssistantReply _price(Product p) {
    final parts = [
      tr('{name} sells for {price} {per}.', {'name': p.name, 'price': Fmt.rs(p.price), 'per': p.perUnit}),
    ];
    if (p.costPrice != null) {
      parts.add(tr('It costs you {cost}, so you make {margin} on each.',
          {'cost': Fmt.rs(p.costPrice!), 'margin': Fmt.rs(p.margin!)}));
    } else {
      parts.add(tr('Add its cost price in Inventory to see your profit on it.'));
    }
    return TextReply(parts.join(' '));
  }

  AssistantReply _bestSeller() {
    final top = metrics.topProductThisMonth(products);
    if (top == null) return TextReply(tr('No product sales yet this month.'));
    return TextReply(tr('{name} is your best seller this month: {amount}, {pct} of your sales.',
        {'name': top.product.name, 'amount': Fmt.rs(top.revenue), 'pct': Fmt.percent(top.share)}));
  }

  AssistantReply _period(String label, Totals t) {
    final args = {
      'when': label,
      'sales': Fmt.rs(t.sales),
      'count': plural(t.saleCount, '{n} sale', '{n} sales'),
      'spent': Fmt.rs(t.expenses),
      'profit': Fmt.rs(t.profit.abs()),
    };
    return TextReply(t.profit >= 0
        ? tr('{when} you sold {sales} from {count} and spent {spent}, so you are {profit} up.', args)
        : tr('{when} you sold {sales} from {count} and spent {spent}, so you are {profit} down.', args));
  }

  String _help() {
    final p = products.where((p) => p.tracksStock).firstOrNull ?? products.firstOrNull;
    final example = p == null ? 'Sold 2 kg rice' : 'Sold ${p.unit == 'pcs' ? '2' : '2 ${p.unit}'} ${p.name.toLowerCase()}';
    return tr('I can record what you sold or bought, and answer questions. Try “{example}”, '
        '“Bought 10 kg rice for 1200”, “Spent 500 on transport”, “How much rice do I have?” or “What should I order?”',
        {'example': example});
  }

  /// A sentence to try, made from this shop's products.
  static String sampleFor(List<Product> products) {
    final p = products.where((p) => p.tracksStock && p.stock > 0).firstOrNull;
    if (p == null) return 'Check stock';
    final q = p.stock >= 2 ? 2 : 1;
    return 'Sold ${p.unit == 'pcs' ? '$q' : '$q ${p.unit}'} ${p.name.toLowerCase()}';
  }

  // ---- Reading the words ----

  /// Romanized Nepali for common goods → English words in product names.
  static final Map<String, String> _nepali = {
    for (final e in nepaliGoods.entries) e.key: e.value.split(' ').first,
    'chamal': 'rice', 'chaamal': 'rice', 'tel': 'oil', 'chini': 'sugar', 'nun': 'salt', 'pitho': 'flour',
    'aata': 'flour', 'dal': 'lentil', 'daal': 'lentil', 'chiya': 'tea', 'dudh': 'milk', 'anda': 'egg',
    'jhola': 'bag', 'jholaa': 'bag', 'batuwa': 'purse', 'kapi': 'journal', 'sabun': 'soap', 'masala': 'spice',
  };

  static String _normalize(String s) => s
      .toLowerCase()
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'[“”"?!]'), ' ')
      .replaceAll(RegExp(r'(?<=\d),(?=\d{2,3}\b)'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _has(String text, List<String> words) =>
      words.any((w) => RegExp('(^|[^a-z])${RegExp.escape(w)}(\$|[^a-z])').hasMatch(text));

  static String _stem(String w) {
    if (w.length > 4 && w.endsWith('ies')) return '${w.substring(0, w.length - 3)}y';
    if (w.length > 4 && w.endsWith('es') && !w.endsWith('ses')) return w.substring(0, w.length - 2);
    if (w.length > 3 && w.endsWith('s') && !w.endsWith('ss')) return w.substring(0, w.length - 1);
    return w;
  }

  /// The products the message is about, with where each name was found: one when it is
  /// clear, more when several fit equally well, none when nothing does.
  ///
  /// A name matches whole ("dhaka topi"), without its spaces ("waiwai" for Wai Wai), by any
  /// word of three letters or more ("topi"), or by a word with a small typo ("basmti").
  List<(Product, int)> _matches(String text) {
    final words = text.split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).map((w) => _nepali[w] ?? w).toList();
    final stems = words.map(_stem).toSet();
    final joined = {...words, for (var i = 0; i + 1 < words.length; i++) words[i] + words[i + 1]};
    final scored = <(Product, int, int)>[];
    for (final p in products) {
      final name = p.name.toLowerCase();
      final compact = name.replaceAll(RegExp(r'[^a-z0-9]'), '');
      var score = 0;
      if (text.contains(name) || (compact.length >= 4 && joined.contains(compact))) {
        score = 100 + name.length;
      } else {
        for (final part in name.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 3).map(_stem)) {
          if (stems.contains(part)) {
            score += part.length * 2;
          } else if (part.length >= 5 && stems.any((w) => _nearly(w, part))) {
            score += part.length * 2 - 1;
          }
        }
        // Two words of the name run together: "dhakatote" for Dhaka tote bag.
        final raw = name.split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).toList();
        for (var i = 0; i + 1 < raw.length; i++) {
          final pair = raw[i] + raw[i + 1];
          if (pair.length >= 5 && (words.contains(pair) || stems.contains(_stem(pair)))) score += pair.length * 2;
        }
      }
      if (score > 0) scored.add((p, _whereSaid(text, name), score));
    }
    if (scored.isEmpty) return const [];
    final top = scored.map((m) => m.$3).reduce((a, b) => a > b ? a : b);
    return [for (final m in scored) if (m.$3 == top) (m.$1, m.$2)];
  }

  /// One letter added, missing, changed or two swapped, or two of those in a long word.
  static bool _nearly(String a, String b) {
    if (a[0] != b[0] || (a.length - b.length).abs() > 2) return false;
    final allowed = b.length >= 8 ? 2 : 1;
    var prev = List<int>.generate(b.length + 1, (j) => j);
    List<int>? before;
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        var d = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + cost].reduce((x, y) => x < y ? x : y);
        if (before != null && i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1]) {
          d = d < before[j - 2] + 1 ? d : before[j - 2] + 1;
        }
        cur[j] = d;
      }
      before = prev;
      prev = cur;
    }
    return prev[b.length] <= allowed;
  }

  /// What the owner called the product: the message without the numbers, units, money and
  /// verbs. "sold 3 packets noodles for 75 by esewa" → "noodles".
  String _saidName(String text) {
    final skip = {
      ..._sellWords, ..._buyWords, ..._payWords, ..._unitWords.keys,
      'i', 'a', 'an', 'the', 'of', 'to', 'for', 'at', 'on', 'by', 'with', 'and', 'in', 'each', 'per',
      'rs', 'npr', 'rupee', 'rupees', 'rupaiya', 'cash', 'esewa', 'today', 'aaja', 'ko', 'dar', 'le', 'ma',
      'yesterday', 'hijo', 'customer', 'just', 'some', 'something', 'thing', 'things', 'item', 'items', 'it',
    };
    return text.split(RegExp(r'[^a-z\-]+')).where((w) => w.isNotEmpty && !skip.contains(w)).join(' ').trim();
  }

  /// Every product, best sellers first, for the owner to pick from.
  List<Product> _byPopularity() => [...products]..sort((a, b) => b.soldLast30Days.compareTo(a.soldLast30Days));

  static const _unitWords = {
    'kg': 'kg', 'kgs': 'kg', 'kilo': 'kg', 'kilos': 'kg', 'kilogram': 'kg', 'kilograms': 'kg', 'kg.': 'kg',
    'g': 'g', 'gm': 'g', 'gms': 'g', 'gram': 'g', 'grams': 'g',
    'l': 'l', 'ltr': 'l', 'ltrs': 'l', 'litre': 'l', 'litres': 'l', 'liter': 'l', 'liters': 'l',
    'ml': 'ml', 'm': 'm', 'metre': 'm', 'metres': 'm', 'meter': 'm', 'meters': 'm',
    'pcs': 'pcs', 'pc': 'pcs', 'piece': 'pcs', 'pieces': 'pcs', 'ota': 'pcs', 'wota': 'pcs', 'wata': 'pcs',
    'packet': 'packet', 'packets': 'packet', 'pkt': 'packet', 'dozen': 'dozen', 'dozens': 'dozen',
    'hour': 'hour', 'hours': 'hour', 'hr': 'hour', 'hrs': 'hour', 'ghanta': 'hour',
  };

  /// "2.5 kg", "500 g", "3": the amount that is not a price.
  /// Where in [text] the product [name] is said: its first word that matches, as said
  /// ("jhola" for Dhaka tote bag), so numbers can be told apart as before or after it.
  int _whereSaid(String text, String name) {
    final exact = text.indexOf(name);
    if (exact >= 0) return exact;
    final compact = name.replaceAll(RegExp(r'[^a-z0-9]'), '');
    final parts = name.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 3).map(_stem).toSet();
    for (final m in RegExp(r'[a-z0-9]+').allMatches(text)) {
      final w = _stem(_nepali[m.group(0)!] ?? m.group(0)!);
      if (RegExp(r'^\d').hasMatch(w)) continue;
      if (parts.contains(w) ||
          parts.any((x) => x.length >= 5 && _nearly(w, x)) ||
          (w.length >= 4 && compact.startsWith(w))) {
        return m.start;
      }
    }
    return text.length;
  }

  (num, String?)? _amount(String text, int? productAt) {
    final re = RegExp(r'(?<![\w.])(\d+(?:\.\d+)?)\s*([a-z]+\.?)?');
    (num, String?)? beforeName;
    (num, String?)? any;
    for (final m in re.allMatches(text)) {
      if (_isMoney(text, m.start, m.end)) continue;
      final unit = _unitWords[m.group(2) ?? ''];
      final hit = (num.parse(m.group(1)!), unit);
      any ??= hit;
      if (productAt != null && m.start < productAt) beforeName = hit;
      if (unit != null) return hit;
    }
    return beforeName ?? any;
  }

  /// A number said as money: "for 300", "at 145", "rs 300", "300 each", "300 rupaiya".
  static bool _isMoney(String text, int start, int end) {
    final before = text.substring(0, start);
    final after = text.substring(end);
    return RegExp(r'(for|at|@|rs\.?|npr|रु|price|rate|dar|mol|mulya|of rs|on|per(\s+[a-z]+)?|jamma|total)\s*$').hasMatch(before) ||
        RegExp(r'^\s*(rs|rupees?|rupaiy?a+|each|per|ko dar|dar\b|ma\b|ko\b|/-)').hasMatch(after);
  }

  /// The money in the message: the amount, and whether it is per unit.
  (num, bool)? _money(String text, int? productAt) {
    final re = RegExp(r'(?<![\w.])(\d+(?:\.\d+)?)');
    for (final m in re.allMatches(text)) {
      if (!_isMoney(text, m.start, m.end)) continue;
      final after = text.substring(m.end);
      final before = text.substring(0, m.start);
      final each = RegExp(r'^\s*(rs|rupees?|rupaiy?a+)?\s*(each|per|a piece|ko dar|dar\b)').hasMatch(after) ||
          RegExp(r'(at|@|rate|dar|per(\s+[a-z]+)?|each)\s*(rs\.?)?\s*$').hasMatch(before);
      return (num.parse(m.group(1)!), each);
    }
    // "1 jhola 800": a number before the product is how many, and one after it the money.
    if (productAt != null && productAt < text.length) {
      final nums = re.allMatches(text).toList();
      final after = [
        for (final m in nums)
          if (m.start > productAt && _unitWords[RegExp(r'^\s*([a-z]+)').firstMatch(text.substring(m.end))?.group(1) ?? ''] == null) m,
      ];
      if (nums.any((m) => m.start < productAt) && after.length == 1) return (num.parse(after.single.group(1)!), false);
    }
    return null;
  }

  /// The price of one, from [money] said for [quantity]. "2 purses 600" can mean 600 for
  /// both or 600 each: it is the one nearer the product's usual price [usual], unless the
  /// owner said it was the total ("jamma", "total").
  int? _unitPrice((num, bool)? money, num quantity, num? usual, String text) {
    if (money == null) return null;
    if (money.$2 || quantity <= 0) return money.$1.round();
    final split = money.$1 / quantity;
    final saidTotal = _has(text, ['jamma', 'total', 'altogether', 'in all', 'sabai', 'in total']);
    if (!saidTotal && usual != null && usual > 0 && quantity > 1 && (money.$1 - usual).abs() < (split - usual).abs()) {
      return money.$1.round();
    }
    return split.round();
  }

  /// [amount] in [unit]; grams become kilograms and so on. Null if it cannot be.
  static num? _toUnit((num, String?) amount, String unit) {
    final (n, said) = amount;
    if (said == null || said == unit || (said == 'pcs' && unit == 'pcs')) return roundQty(n);
    final f = switch ('$said>$unit') {
      'g>kg' || 'ml>l' => 0.001,
      'kg>g' || 'l>ml' => 1000,
      'dozen>pcs' => 12,
      _ => null,
    };
    if (f != null) return roundQty(n * f);
    if (said == 'pcs') return roundQty(n);
    return null;
  }

  static String _method(String text) => _has(text, ['esewa', 'e-sewa']) ? 'eSewa' : 'Cash';

  String _expenseWhat(String text) {
    final m = RegExp(r'\b(?:on|for)\s+(?!rs\b)([a-z][a-z \-]*)').firstMatch(text);
    if (m != null) return m.group(1)!.replaceAll(RegExp(r'\b(by|with|in|using) (cash|esewa)\b.*'), '').trim();
    return text
        .replaceAll(RegExp(r'\d+(?:\.\d+)?'), '')
        .replaceAll(RegExp('\\b(${[..._payWords, ..._buyWords, 'rs', 'rupees', 'today', 'aaja', 'by', 'cash', 'esewa'].join('|')})\\b'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _expenseCategory(String what) {
    if (RegExp(r'rent|bhada').hasMatch(what)) return 'Rent';
    if (RegExp(r'transport|taxi|bus|fuel|petrol|delivery|courier').hasMatch(what)) return 'Transport';
    if (RegExp(r'electric|bijuli|water|internet|phone|bill').hasMatch(what)) return 'Bills';
    if (RegExp(r'salary|wage|staff|talab').hasMatch(what)) return 'Wages';
    if (RegExp(r'pack|bag|box|material|supply|supplies').hasMatch(what)) return 'Supplies';
    return 'Other expenses';
  }

  static String _sentence(String s) => s.isEmpty ? s : '${s[0].toUpperCase()}${s.substring(1)}';

  static String _list(Iterable<String> items) {
    final l = items.toList();
    if (l.length <= 1) return l.join();
    return '${l.sublist(0, l.length - 1).join(', ')}${tr(' and ')}${l.last}';
  }
}

/// Kept for tests and older callers: a sale, purchase or expense draft from a
/// sentence, or null when it is not one (or not allowed).
class ProductAwareInterpreter {
  const ProductAwareInterpreter._();

  static TransactionDraft? interpret(String phrase, List<Product> products) {
    final reply = AssistantBrain(products: products, metrics: BusinessMetrics(const [], now: DateTime.now()))
        .respond(phrase);
    return reply is DraftReply ? reply.draft : null;
  }
}
