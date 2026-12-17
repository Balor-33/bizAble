import '../../app/format.dart';
import '../../domain/business_metrics.dart';
import '../../domain/business_transaction.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';

/// What the assistant answers: a message, or a record to check and save.
sealed class AssistantReply {
  const AssistantReply();
}

class TextReply extends AssistantReply {
  const TextReply(this.text);
  final String text;
}

class DraftReply extends AssistantReply {
  const DraftReply(this.draft);
  final TransactionDraft draft;
}

/// The BizAble assistant's understanding of typed (or spoken) messages.
///
/// It runs on the phone with rules, not a language model: it records sales,
/// purchases and expenses, and answers questions about stock, prices and
/// money. A sale is only ever of a product in the inventory, and never more
/// than is in stock.
class AssistantBrain {
  AssistantBrain({required this.products, required this.metrics});

  final List<Product> products;
  final BusinessMetrics metrics;

  AssistantReply respond(String message) {
    final text = _normalize(message);
    if (text.isEmpty) return const TextReply('Tell me what you sold or bought, or ask about your stock.');

    final kind = _kind(text);
    if (kind != null) return _record(kind, text);

    if (_has(text, ['order', 'reorder', 'restock', 'buy more', 'should i buy'])) return _whatToOrder();
    if (_has(text, ['low', 'running out', 'finishing', 'sakiyo', 'sakdai'])) return _lowStock();
    if (_has(text, ['best', 'top', 'most sold', 'selling most', 'popular'])) return _bestSeller();
    final asked = _findProduct(text);
    if (asked != null && _has(text, ['price', 'cost', 'rate', 'how much is', 'kati ho', 'margin', 'profit on'])) {
      return _price(asked.$1);
    }
    if (asked != null) return _stockOf(asked.$1);
    if (_has(text, ['stock', 'inventory', 'have left', 'how much', 'how many', 'kati cha'])) return _allStock();
    if (_has(text, ['week'])) return _period('This week', metrics.thisWeek);
    if (_has(text, ['month'])) return _period('This month', metrics.monthToDate);
    if (_has(text, ['today', 'summary', 'aaja', 'profit', 'sales', 'earn', 'made'])) {
      return _period('Today', metrics.todayTotals);
    }
    return TextReply(_help());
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

  AssistantReply _record(TransactionType type, String text) {
    final found = _findProduct(text);
    final amount = _amount(text, found?.$2);
    final money = _money(text, found?.$2);

    if (type == TransactionType.sale) {
      if (found == null) {
        return TextReply(
          products.isEmpty
              ? 'You have no products yet. Add them in Inventory, then tell me what you sold.'
              : 'I can only record sales of products in your inventory, and I did not find one in that. '
                    'You have ${_list(products.map((p) => p.name))}.',
        );
      }
      final p = found.$1;
      final quantity = amount == null ? 1 : _toUnit(amount, p.unit);
      if (quantity == null) {
        return TextReply('${p.name} is counted in ${p.unit}. Say the amount in ${p.unit}, such as “2 ${p.unit}”.');
      }
      if (p.tracksStock && quantity > p.stock) {
        return TextReply(
          p.stock <= 0
              ? 'You have no ${p.name} left in stock, so I can’t record that sale.'
              : 'You only have ${p.stockLabel} of ${p.name}, so you can’t sell ${p.amountLabel(quantity)}.',
        );
      }
      final each = _unitPrice(money, quantity) ?? p.price;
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
        return TextReply('How much ${p.name} did you buy? Say it in ${p.unit}, such as “bought 10 ${p.unit} ${p.name} for 1200”.');
      }
      final each = _unitPrice(money, quantity) ?? p.costPrice;
      if (each == null) {
        return TextReply('What did you pay for the ${p.amountLabel(quantity)} of ${p.name}? '
            'Say it like “bought ${p.amountLabel(quantity)} ${p.name} for 1200”.');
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
      return const TextReply('How much was it? Say it like “spent 500 on transport” or “paid 15000 for rent”.');
    }
    final what = _expenseWhat(text);
    if (what.isEmpty) return const TextReply('What was it for? Say it like “spent 500 on transport”.');
    return DraftReply(TransactionDraft(
      type: TransactionType.expense,
      description: _sentence(what),
      category: _expenseCategory(what),
      amount: total.round(),
      paymentMethod: _method(text),
    ));
  }

  // ---- Questions ----

  AssistantReply _stockOf(Product p) {
    if (!p.tracksStock) return TextReply('${p.name} is a service, so it has no stock. It sells for ${Fmt.rs(p.price)} ${p.perUnit}.');
    final parts = ['You have ${p.stockLabel} of ${p.name}.'];
    if (p.isLowStock) parts.add('That is low (you are warned at ${p.amountLabel(p.lowStockThreshold)}).');
    if (p.soldLast30Days > 0) parts.add('You sold ${p.amountLabel(p.soldLast30Days)} in the last 30 days.');
    if (p.onOrder != null) parts.add('${p.amountLabel(p.onOrder!)} is on order.');
    if (p.suggestedOrder != null) parts.add('I suggest ordering ${p.amountLabel(p.suggestedOrder!)}.');
    return TextReply(parts.join(' '));
  }

  AssistantReply _allStock() {
    final stocked = products.where((p) => p.tracksStock).toList();
    if (stocked.isEmpty) return const TextReply('You have no stocked products yet. Add them in Inventory.');
    final low = stocked.where((p) => p.isLowStock).length;
    final lines = [
      for (final p in stocked) '${p.name}: ${p.stockLabel}${p.isLowStock ? ' (low)' : ''}',
    ];
    return TextReply('Your stock: ${lines.join('; ')}.'
        '${low == 0 ? ' Nothing is low.' : ' $low ${low == 1 ? 'product is' : 'products are'} low.'}');
  }

  AssistantReply _lowStock() {
    final low = products.where((p) => p.isLowStock).toList();
    if (low.isEmpty) return const TextReply('Nothing is running low. Everything is above its warning level.');
    return TextReply('Running low: ${_list(low.map((p) => '${p.name} (${p.stockLabel} left)'))}. '
        'Tap Order on the product to ask your dealer for more.');
  }

  AssistantReply _whatToOrder() {
    final picks = products.where((p) => p.suggestedOrder != null || p.isLowStock).toList();
    if (picks.isEmpty) return const TextReply('You don’t need to order anything yet. I’ll suggest it when stock runs low.');
    return TextReply('I suggest ordering ${_list(picks.map((p) => p.suggestedOrder != null
        ? '${p.amountLabel(p.suggestedOrder!)} of ${p.name}'
        : 'more ${p.name}'))}. That covers about two weeks of sales. Tap Order on each product in Inventory.');
  }

  AssistantReply _price(Product p) {
    final parts = ['${p.name} sells for ${Fmt.rs(p.price)} ${p.perUnit}.'];
    if (p.costPrice != null) {
      parts.add('It costs you ${Fmt.rs(p.costPrice!)}, so you make ${Fmt.rs(p.margin!)} on each.');
    } else {
      parts.add('Add its cost price in Inventory to see your profit on it.');
    }
    return TextReply(parts.join(' '));
  }

  AssistantReply _bestSeller() {
    final top = metrics.topProductThisMonth(products);
    if (top == null) return const TextReply('No product sales yet this month.');
    return TextReply('${top.product.name} is your best seller this month: ${Fmt.rs(top.revenue)}, '
        '${Fmt.percent(top.share)} of your sales.');
  }

  AssistantReply _period(String label, Totals t) => TextReply(
    '$label you sold ${Fmt.rs(t.sales)} from ${t.saleCount} ${t.saleCount == 1 ? 'sale' : 'sales'} and spent '
    '${Fmt.rs(t.expenses)}, so you are ${t.profit >= 0 ? '${Fmt.rs(t.profit)} up' : '${Fmt.rs(-t.profit)} down'}.',
  );

  String _help() {
    final p = products.where((p) => p.tracksStock).firstOrNull ?? products.firstOrNull;
    final example = p == null ? 'Sold 2 kg rice' : 'Sold ${p.unit == 'pcs' ? '2' : '2 ${p.unit}'} ${p.name.toLowerCase()}';
    return 'I can record what you sold or bought, and answer questions. Try “$example”, '
        '“Bought 10 kg rice for 1200”, “Spent 500 on transport”, “How much rice do I have?” or “What should I order?”';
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
  static const _nepali = {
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

  /// The product the message is about, with where its name was found.
  (Product, int)? _findProduct(String text) {
    final words = text.split(RegExp(r'[^a-z0-9]+')).where((w) => w.isNotEmpty).map((w) => _nepali[w] ?? w).toList();
    final stems = words.map(_stem).toSet();
    (Product, int, int)? best;
    for (final p in products) {
      final name = p.name.toLowerCase();
      var score = 0;
      if (text.contains(name)) {
        score = 100 + name.length;
      } else {
        final parts = name.split(RegExp(r'[^a-z0-9]+')).where((w) => w.length >= 3).map(_stem);
        score = parts.where(stems.contains).fold(0, (a, w) => a + w.length);
      }
      if (score > 0 && (best == null || score > best.$3)) {
        final at = text.indexOf(name.split(' ').first);
        best = (p, at < 0 ? text.length : at, score);
      }
    }
    return best == null ? null : (best.$1, best.$2);
  }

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
    return RegExp(r'(for|at|@|rs\.?|npr|रु|price|rate|of rs|on)\s*$').hasMatch(before) ||
        RegExp(r'^\s*(rs|rupees?|rupaiy?a+|each|per|ko dar|ma\b|ko\b)').hasMatch(after);
  }

  /// The money in the message: the amount, and whether it is per unit.
  (num, bool)? _money(String text, int? productAt) {
    final re = RegExp(r'(?<![\w.])(\d+(?:\.\d+)?)');
    for (final m in re.allMatches(text)) {
      if (!_isMoney(text, m.start, m.end)) continue;
      final after = text.substring(m.end);
      final before = text.substring(0, m.start);
      final each = RegExp(r'^\s*(rs|rupees?|rupaiy?a+)?\s*(each|per|a piece|ko dar)').hasMatch(after) ||
          RegExp(r'(at|@|rate)\s*(rs\.?)?\s*$').hasMatch(before);
      return (num.parse(m.group(1)!), each);
    }
    return null;
  }

  static int? _unitPrice((num, bool)? money, num quantity) {
    if (money == null) return null;
    return money.$2 ? money.$1.round() : (money.$1 / quantity).round();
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
    return '${l.sublist(0, l.length - 1).join(', ')} and ${l.last}';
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
