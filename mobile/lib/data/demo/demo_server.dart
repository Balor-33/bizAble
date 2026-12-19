import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../../app/format.dart';
import '../../domain/product.dart' show qtyText, roundQty;
import '../../l10n/l10n.dart';

part 'demo_seed.dart';

/// The BizAble API, answered on the phone, for the demo build (`--dart-define=DEMO=true`).
///
/// It stands in for the server behind [http.Client], so every screen works as it does
/// for a shop: selling with receipts and eSewa invoices, who owes what, dealers' bills,
/// orders, returns, stock and notifications. It needs no internet, starts from the
/// same sample shop on every launch, and follows the server's rules (nothing sold
/// beyond stock, average cost, invoices overdue a week after they are issued).
///
/// What the customer and the dealer do happens here too: [customerPaysEsewa],
/// [completeEsewa], and a dealer answering an order with a bill a few seconds later.
/// [changes] fires when one of them changes the shop's data.
class DemoServer extends http.BaseClient {
  DemoServer({DateTime Function()? clock, this.dealerDelay = const Duration(seconds: 6)})
    : _clock = clock ?? DateTime.now {
    _seed(this, _clock());
  }

  final DateTime Function() _clock;

  /// How long a dealer takes to answer an order with a bill.
  final Duration dealerDelay;

  final _changes = StreamController<void>.broadcast();

  /// Something happened outside the app: a customer paid, a dealer sent a bill.
  Stream<void> get changes => _changes.stream;

  /// Where pay links point. The pages exist only on a real server.
  static const payBase = 'https://bizable.onrender.com/pay';

  // ---- the shop ----

  final _business = <String, dynamic>{
    'id': 'b-sarita',
    'name': 'Sarita Handicrafts',
    'ownerName': 'Sarita Adhikari',
    'location': 'Lakeside, Pokhara',
    'currency': 'NPR',
    'timezone': 'Asia/Kathmandu',
    'isSample': false,
  };
  final _products = <_Product>[];
  final _txns = <_Txn>[];
  final _parties = <_Party>[];
  final _invoices = <_Invoice>[];
  final _orders = <_Order>[];
  final _notes = <_Note>[];
  final _payments = <String, _Payment>{};
  final _timers = <Timer>[];
  Map<String, dynamic> _prefs = {};
  int _invoiceSeq = 0;
  int _ids = 0;

  static const _google = {'id': 'u-sarita', 'name': 'Sarita Adhikari', 'email': 'sarita@example.com', 'isGuest': false};
  static const _guest = {'id': 'u-guest', 'name': 'Guest', 'email': null, 'isGuest': true};

  String _id(String prefix) => '$prefix-${++_ids}';
  DateTime get _now => _clock();
  DateTime get _today => DateTime(_now.year, _now.month, _now.day);

  /// Stops the dealers' timers (tests).
  @override
  void close() {
    for (final t in _timers) {
      t.cancel();
    }
    _changes.close();
  }

  // ---- HTTP ----

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final body = request is http.Request && request.body.isNotEmpty ? jsonDecode(request.body) : null;
    var path = request.url.path;
    if (path.startsWith('/v1')) path = path.substring(3);
    int status;
    Object? data;
    try {
      final auth = request.headers['Authorization'] ?? request.headers['authorization'];
      (status, data) = _route(request.method, path, request.url.queryParameters, body, auth);
    } on _Fail catch (e) {
      status = e.status;
      data = {
        'error': {'code': e.code, 'message': e.message, 'fields': e.fields},
      };
    }
    final bytes = data == null ? <int>[] : utf8.encode(jsonEncode(data));
    return http.StreamedResponse(
      Stream.value(bytes),
      status,
      headers: {'content-type': 'application/json; charset=utf-8'},
      request: request,
    );
  }

  (int, Object?) _route(String method, String path, Map<String, String> query, dynamic body, String? auth) {
    final parts = path.split('/').where((s) => s.isNotEmpty).toList();
    final m = '$method ${parts.isEmpty ? '' : parts.first}';
    Map<String, dynamic> b() => ((body as Map?) ?? const {}).cast<String, dynamic>();
    String at(int i) => parts.length > i ? Uri.decodeComponent(parts[i]) : '';

    // Sign-in needs no token.
    switch ((method, path)) {
      case ('POST', '/auth/google') || ('POST', '/auth/dev'):
        return (200, _signIn(_google));
      case ('POST', '/auth/guest'):
        return (200, _signIn(_guest));
      case ('POST', '/auth/refresh'):
        final token = b()['refreshToken'] as String? ?? '';
        final user = _userFor(token.replaceFirst('demo-r-', 'demo-a-'));
        if (user == null) throw _Fail(401, 'unauthorized', 'Please sign in.');
        return (200, _signIn(user));
      case ('POST', '/auth/logout'):
        return (204, null);
    }

    final user = _userFor((auth ?? '').replaceFirst('Bearer ', ''));
    if (user == null) throw _Fail(401, 'unauthorized', 'Please sign in.');
    final guest = user['isGuest'] == true;
    const googleOnly = {'invoices', 'bills', 'customers', 'dealers', 'orders', 'payments'};
    if (guest && parts.isNotEmpty && googleOnly.contains(parts.first)) {
      throw _Fail(403, 'google_required',
          'Sign in with Google to use invoices, bills and payments. Your guest records are kept.');
    }

    switch (m) {
      case 'POST auth':
        if (at(1) == 'guest' && at(2) == 'upgrade') return (200, _signIn(_google));
      case 'GET me':
        if (parts.length == 1) return (200, user);
        if (at(1) == 'preferences') return (200, _prefs);
      case 'PUT me':
        _prefs = {..._prefs, ...b()};
        return (200, _prefs);
      case 'GET business':
        return (200, _business);
      case 'POST business' || 'PATCH business':
        for (final k in ['name', 'ownerName', 'location']) {
          if (b()[k] != null) _business[k] = b()[k];
        }
        return (method == 'POST' ? 201 : 200, _business);
      case 'GET products':
        if (parts.length == 1) return (200, [for (final p in _products) _productJson(p)]);
        return (200, _productJson(_product(at(1))));
      case 'POST products':
        if (parts.length == 1) return (201, _productJson(_newProduct(b())));
        if (at(2) == 'stock-adjustments') return (201, _productJson(_adjust(_product(at(1)), b())));
      case 'PATCH products':
        return (200, _productJson(_patchProduct(_product(at(1)), b())));
      case 'GET transactions':
        final from = query['from'] == null ? null : DateTime.parse(query['from']!);
        final list = _txns.where((t) => from == null || !t.occurredAt.isBefore(from)).toList()
          ..sort((x, y) => y.occurredAt.compareTo(x.occurredAt));
        return (200, {'items': [for (final t in list) t.json()], 'nextCursor': null});
      case 'POST transactions':
        return (201, _record(b()));
      case 'DELETE transactions':
        _deleteRecord(at(1));
        return (204, null);
      case 'POST insights':
        return (200, _insights(b()));
      case 'GET reports':
        if (at(1) == 'dashboard') return (200, _dashboard());
        if (at(1) == 'products') return (200, _productReport(query['from'], query['to']));
      case 'GET invoices':
        if (parts.length == 1) {
          final list = _invoices.where((i) => i.sale && i.status != 'draft').where((i) {
            if (query['overdue'] == 'true') return i.overdueDays(_today) > 0;
            final s = query['status'];
            return s == null || s.split(',').contains(i.status);
          }).toList()
            ..sort((x, y) => y.date.compareTo(x.date));
          return (200, {'items': [for (final i in list) _invoiceJson(i)], 'nextCursor': null});
        }
        return (200, _invoiceJson(_invoice(at(1), sale: true)));
      case 'POST invoices':
        if (parts.length == 1) return (201, _invoiceJson(_createInvoice(b())));
        final inv = _invoice(at(1), sale: true);
        switch (at(2)) {
          case 'issue':
            _issue(inv);
            return (200, _invoiceJson(inv));
          case 'cancel':
            _cancel(inv);
            return (200, _invoiceJson(inv));
          case 'mark-paid':
            _payCash(inv, b()['amountPaisa'] as int?);
            return (200, _invoiceJson(inv));
          case 'share':
            return (200, _share(inv, b()['channel'] == 'demo_messenger'));
          case 'returns':
            return (201, _return(inv, b()));
        }
      case 'GET bills':
        if (parts.length == 1) {
          final s = query['status'];
          final list = _invoices.where((i) => !i.sale && (s == null || s.split(',').contains(i.status))).toList()
            ..sort((x, y) => y.createdAt.compareTo(x.createdAt));
          return (200, {'items': [for (final i in list) _invoiceJson(i)], 'nextCursor': null});
        }
        return (200, _invoiceJson(_invoice(at(1), sale: false)));
      case 'POST bills':
        final bill = _invoice(at(1), sale: false);
        switch (at(2)) {
          case 'accept':
            _accept(bill, b());
            final payment = b()['payNow'] == true ? _startEsewa(bill) : null;
            return (200, {'bill': _invoiceJson(bill), 'payment': payment});
          case 'reject':
            _reject(bill, (b()['reason'] as String? ?? '').trim());
            return (200, _invoiceJson(bill));
          case 'mark-paid':
            _payCash(bill, b()['amountPaisa'] as int?);
            return (200, _invoiceJson(bill));
          case 'payments':
            return (201, _startEsewa(bill));
          case 'returns':
            return (201, _return(bill, b()));
        }
      case 'GET payments':
        final p = _payments[at(1)] ?? (throw _notFound('payment'));
        return (200, p.json(_invoices.firstWhere((i) => i.id == p.invoiceId)));
      case 'GET customers':
        if (parts.length == 1) return (200, _owing());
        if (at(2) == 'statement') return (200, _statement(_customer(at(1))));
      case 'POST customers':
        final c = _customer(at(1));
        if (at(2) == 'payments') {
          return (200, _payToward(c, b()['amountPaisa'] as int? ?? 0, method: b()['method'] == 'esewa' ? 'esewa' : 'cash'));
        }
        if (at(2) == 'reminder') return (200, _reminder(c));
      case 'GET dealers':
        return (200, [for (final d in _parties.where((p) => p.dealer)) _dealerJson(d)]);
      case 'GET orders':
        final s = query['status'];
        final list = _orders.where((o) => s == null || s.split(',').contains(o.status)).toList()
          ..sort((x, y) => y.createdAt.compareTo(x.createdAt));
        return (200, [for (final o in list) _orderJson(o)]);
      case 'POST orders':
        if (parts.length == 1) return (201, _orderJson(_order(b())));
        if (at(2) == 'cancel') {
          final o = _orders.where((o) => o.id == at(1)).firstOrNull ?? (throw _notFound('order'));
          if (o.status != 'sent') throw _Fail(409, 'invalid_status', 'Only an order still waiting can be cancelled.');
          o.status = 'cancelled';
          return (200, _orderJson(o));
        }
      case 'GET notifications':
        final list = [..._notes]..sort((x, y) => y.createdAt.compareTo(x.createdAt));
        return (200, {'items': [for (final n in list) n.json()], 'unreadCount': _notes.where((n) => !n.read).length});
      case 'POST notifications':
        for (final n in _notes) {
          if (at(1) == 'read-all' || n.id == at(1)) n.read = true;
        }
        return (204, null);
      case 'POST devices' || 'DELETE devices':
        return (204, null);
      case 'GET data':
        return (200, _export(at(2)));
      case 'POST data':
        throw _invalid('Importing a file needs the BizAble server. This demo shows a sample shop.');
    }
    throw _Fail(404, 'not_found', 'Not found.');
  }

  Map<String, dynamic> _signIn(Map<String, dynamic> user) => {
    'accessToken': 'demo-a-${user['id']}',
    'refreshToken': 'demo-r-${user['id']}',
    'expiresIn': 3600,
    'user': user,
    'isNewUser': false,
  };

  Map<String, dynamic>? _userFor(String token) => switch (token) {
    'demo-a-u-sarita' => _google,
    'demo-a-u-guest' => _guest,
    _ => null,
  };

  // ---- products and stock ----

  _Product _product(String id) => _products.where((p) => p.id == id).firstOrNull ?? (throw _notFound('product'));

  Map<String, dynamic> _productJson(_Product p) {
    final since = _now.subtract(const Duration(days: 30));
    final sales = _txns.where((t) => t.productId == p.id && t.type == 'sale' && t.occurredAt.isAfter(since));
    final sold = sales.fold<num>(0, (a, t) => a + (t.quantity ?? 0));
    final counts = <num, int>{};
    for (final t in _txns.where((t) => t.productId == p.id && t.type == 'sale' && t.quantity != null)) {
      counts[t.quantity!] = (counts[t.quantity!] ?? 0) + 1;
    }
    final usual = (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(3);
    final onOrder = _orders
        .where((o) => o.productId == p.id && o.status == 'sent')
        .fold<num>(0, (a, o) => a + o.quantity);
    final low = p.tracksStock && p.low != null && p.stock <= p.low!;
    final suggested = low ? max(max((p.low! * 2 - p.stock).ceil(), (sold / 2).ceil()), 1) : null;
    return {
      'id': p.id,
      'name': p.name,
      'pricePaisa': p.pricePaisa,
      'costPricePaisa': p.costPaisa,
      'unit': p.unit,
      'tracksStock': p.tracksStock,
      'stock': p.tracksStock ? qtyText(p.stock) : null,
      'lowStockThreshold': p.tracksStock && p.low != null ? qtyText(p.low!) : null,
      'isLowStock': low,
      'imageUrl': null,
      'archived': false,
      'soldLast30Days': qtyText(sold),
      'usualQuantities': [for (final e in usual) qtyText(e.key)],
      'suggestedOrder': suggested == null ? null : '$suggested',
      'onOrder': onOrder > 0 ? qtyText(onOrder) : null,
    };
  }

  _Product _newProduct(Map<String, dynamic> j) {
    final name = (j['name'] as String? ?? '').trim();
    if (name.isEmpty) throw _invalid('Give the product a name.', {'name': 'Required'});
    if (_products.any((p) => p.name.toLowerCase() == name.toLowerCase())) {
      throw _Fail(409, 'product_exists', 'You already have a product called $name.');
    }
    final p = _Product(
      _id('p'),
      name,
      j['pricePaisa'] as int? ?? 0,
      costPaisa: j['costPricePaisa'] as int?,
      unit: j['unit'] as String? ?? 'pcs',
      tracksStock: j['tracksStock'] as bool? ?? true,
      low: _qty(j['lowStockThreshold']),
    );
    _products.add(p);
    final opening = _qty(j['stock']) ?? 0;
    if (opening > 0) _move(p, opening);
    return p;
  }

  _Product _patchProduct(_Product p, Map<String, dynamic> j) {
    if (j['name'] != null) p.name = (j['name'] as String).trim();
    if (j['pricePaisa'] != null) p.pricePaisa = j['pricePaisa'] as int;
    if (j.containsKey('costPricePaisa')) p.costPaisa = j['costPricePaisa'] as int?;
    if (j.containsKey('lowStockThreshold')) p.low = _qty(j['lowStockThreshold']);
    return p;
  }

  _Product _adjust(_Product p, Map<String, dynamic> j) {
    final delta = _qty(j['delta']) ?? 0;
    if (delta == 0) throw _invalid('The change cannot be zero.');
    _move(p, delta);
    return p;
  }

  static num? _qty(Object? v) => v == null ? null : roundQty(num.parse(L.latin('$v')));

  /// Moves stock; refuses to go below zero; tells the owner when it falls to the alert level.
  void _move(_Product p, num delta) {
    if (!p.tracksStock || delta == 0) return;
    final before = p.stock;
    final after = roundQty(before + delta)!;
    if (after < 0 && delta < 0) throw _insufficient(p, -delta);
    p.stock = after;
    final low = p.low;
    if (low != null && before > low && low >= after) {
      _notify('low_stock', productId: p.id, args: {'product': p.name, 'stock': qtyText(after), 'unit': p.unit});
    }
  }

  _Fail _insufficient(_Product p, num wanted) => _Fail(
    409,
    'insufficient_stock',
    'Only ${qtyText(p.stock)} ${p.unit} of ${p.name} in stock.',
    {'productId': p.id, 'available': qtyText(p.stock), 'requested': qtyText(wanted)},
  );

  /// Goods came in at [unitCost] each: the cost price becomes the average of what is on the shelf
  /// and the new goods.
  void _receive(_Product p, num quantity, int unitCost) {
    final held = p.tracksStock ? max(p.stock, 0) : 0;
    if (p.costPaisa == null || held == 0 || quantity <= 0) {
      p.costPaisa = unitCost;
    } else {
      p.costPaisa = ((held * p.costPaisa! + quantity * unitCost) / (held + quantity)).round();
    }
  }

  // ---- sales, purchases and expenses ----

  Map<String, dynamic> _record(Map<String, dynamic> j) {
    final amount = j['amountPaisa'] as int? ?? 0;
    final description = (j['description'] as String? ?? '').trim();
    if (amount <= 0) throw _invalid('The amount must be above zero.', {'amountPaisa': 'Must be above zero'});
    if (description.isEmpty) throw _invalid('Say what it was.', {'description': 'Required'});
    final sale = j['type'] == 'sale';
    final quantity = _qty(j['quantity']);
    final product = j['productId'] == null ? null : _product(j['productId'] as String);
    if (product != null && quantity == null) throw _invalid('A record naming a product needs a quantity.');
    int? cost;
    var stockPart = 0;
    if (product != null) {
      if (sale) {
        _move(product, -quantity!);
        cost = !product.tracksStock ? 0 : (product.costPaisa == null ? null : (quantity * product.costPaisa!).round());
      } else {
        if (product.tracksStock) {
          _receive(product, quantity!, (amount / quantity).round());
          stockPart = amount;
        }
        _move(product, quantity!);
      }
    }
    final t = _Txn(
      _id('t'),
      sale ? 'sale' : 'expense',
      description,
      j['category'] as String? ?? (sale ? 'Sale' : 'Other'),
      amount,
      j['occurredAt'] == null ? _now : DateTime.parse(j['occurredAt'] as String),
      quantity: quantity,
      unit: j['unit'] as String? ?? product?.unit,
      unitPricePaisa: j['unitPricePaisa'] as int?,
      paymentMethod: j['paymentMethod'] as String?,
      productId: product?.id,
      source: j['source'] as String? ?? 'manual',
      costPaisa: sale ? cost : null,
      stockPaisa: stockPart,
    );
    _txns.add(t);
    return {'transaction': t.json(), 'product': product == null ? null : _productJson(product)};
  }

  void _deleteRecord(String id) {
    final t = _txns.where((t) => t.id == id).firstOrNull ?? (throw _notFound('record'));
    if (t.invoiceId != null) {
      throw _Fail(409, 'from_invoice', 'This came from an invoice or a bill. Change it there instead.');
    }
    final p = t.productId == null ? null : _products.where((p) => p.id == t.productId).firstOrNull;
    if (p != null && t.quantity != null) _move(p, t.type == 'sale' ? t.quantity! : -t.quantity!);
    _txns.remove(t);
  }

  // ---- invoices and bills ----

  _Invoice _invoice(String id, {required bool sale}) =>
      _invoices.where((i) => i.id == id && i.sale == sale).firstOrNull ?? (throw _notFound(sale ? 'invoice' : 'bill'));

  _Party _customerFor(Map<String, dynamic>? ref, {required bool cash}) {
    if (ref == null) {
      if (!cash) throw _invalid('Give either customer or customerId.');
      return _parties.firstWhere((p) => p.name == 'Cash customer',
          orElse: () => _parties.addAnd(_Party(_id('c'), 'Cash customer')));
    }
    final name = (ref['name'] as String? ?? '').trim();
    if (name.isEmpty) throw _invalid('Enter the customer\'s name.', {'customer.name': 'Required'});
    final phone = ref['phone'] == null ? null : _phone(ref['phone'] as String);
    // No phone: the one customer of that name, as the server does ("Hari" on credit twice is one Hari).
    final named = _parties.where((p) => !p.dealer && p.name.toLowerCase() == name.toLowerCase()).toList();
    if (phone == null && named.length == 1) return named.single;
    final found = _parties.where((p) => !p.dealer &&
        (phone != null ? p.phone == phone : p.phone == null && p.name.toLowerCase() == name.toLowerCase()));
    if (found.isNotEmpty) return found.first..name = name;
    return _parties.addAnd(_Party(_id('c'), name, phone: phone));
  }

  static String _phone(String raw) {
    var p = L.latin(raw).replaceAll(RegExp(r'[\s\-()]'), '');
    if (p.startsWith('00')) p = '+${p.substring(2)}';
    if (!p.startsWith('+')) {
      if (RegExp(r'^9[78]\d{8}$').hasMatch(p) || RegExp(r'^0?1\d{6,7}$').hasMatch(p)) {
        p = '+977${p.replaceFirst(RegExp('^0'), '')}';
      } else if (RegExp(r'^977\d{8,10}$').hasMatch(p)) {
        p = '+$p';
      } else {
        throw _invalid('Enter a phone number such as 9812345678', {'customer.phone': 'Enter a phone number such as 9812345678'});
      }
    }
    if (!RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(p)) {
      throw _invalid('Enter a phone number such as 9812345678', {'customer.phone': 'Enter a phone number such as 9812345678'});
    }
    return p;
  }

  List<_Line> _lines(List lines) {
    if (lines.isEmpty) throw _invalid('Add at least one item.');
    return [
      for (final (i, raw) in lines.indexed)
        () {
          final l = (raw as Map).cast<String, dynamic>();
          final product = l['productId'] == null ? null : _product(l['productId'] as String);
          final quantity = _qty(l['quantity']) ?? 0;
          if (quantity <= 0) throw _invalid('Each quantity must be above zero.', {'lines.$i.quantity': 'Must be above zero'});
          final rate = l['ratePaisa'] as int? ?? product?.pricePaisa ??
              (throw _invalid('A line without a product needs a rate.'));
          final description = (l['description'] as String? ?? '').trim();
          return _Line(
            _id('l'),
            productId: product?.id,
            description: description.isNotEmpty ? description : product!.name,
            quantity: quantity,
            unit: product?.unit ?? l['unit'] as String? ?? 'pcs',
            ratePaisa: rate,
          );
        }(),
    ];
  }

  void _sums(_Invoice inv, Map<String, dynamic>? discount) {
    final subtotal = inv.lines.fold<int>(0, (a, l) => a + l.lineTotalPaisa);
    inv.subtotalPaisa = subtotal;
    inv.discountType = discount?['type'] as String?;
    inv.discountPercent = null;
    inv.discountPaisa = 0;
    if (inv.discountType == 'percent') {
      inv.discountPercent = num.parse('${discount!['value']}');
      inv.discountPaisa = (subtotal * inv.discountPercent! / 100).round();
    } else if (inv.discountType == 'amount') {
      final amount = discount!['valuePaisa'] as int;
      if (amount > subtotal) throw _invalid('The discount is more than the subtotal.', {'discount': 'Must not be more than the subtotal'});
      inv.discountPaisa = amount;
    }
    inv.totalPaisa = subtotal - inv.discountPaisa;
  }

  _Invoice _createInvoice(Map<String, dynamic> j) {
    final cash = j['cashSale'] == true;
    final customer = _customerFor((j['customer'] as Map?)?.cast(), cash: cash);
    final inv = _Invoice(_id('i'), sale: true, party: customer, lines: _lines(j['lines'] as List? ?? const []),
        createdAt: _now)
      ..note = (j['note'] as String?)?.trim();
    _sums(inv, (j['discount'] as Map?)?.cast());
    if (j['issue'] == true || cash) _issue(inv);
    _invoices.add(inv);
    if (cash) _settle(inv, inv.amountDuePaisa, 'cash');
    return inv;
  }

  void _issue(_Invoice inv) {
    if (inv.status != 'draft') throw _Fail(409, 'invalid_status', 'Only a draft invoice can be issued.');
    if (inv.totalPaisa <= 0) throw _invalid('The invoice total must be above zero.');
    final wanted = <String, num>{};
    for (final l in inv.lines.where((l) => l.productId != null)) {
      wanted[l.productId!] = (wanted[l.productId!] ?? 0) + l.quantity;
    }
    // Every line is checked before any stock moves.
    for (final e in wanted.entries) {
      final p = _product(e.key);
      if (p.tracksStock && p.stock - e.value < 0) throw _insufficient(p, e.value);
    }
    for (final e in wanted.entries) {
      _move(_product(e.key), -e.value);
    }
    int? cost = 0;
    for (final l in inv.lines) {
      final p = l.productId == null ? null : _product(l.productId!);
      if (p == null || !p.tracksStock) continue;
      l.unitCostPaisa = p.costPaisa;
      cost = cost == null || p.costPaisa == null ? null : cost + (l.quantity * p.costPaisa!).round();
    }
    inv.costPaisa = cost;
    inv.number = 'INV-${(++_invoiceSeq).toString().padLeft(4, '0')}';
    inv.status = 'unpaid';
    inv.issuedAt = _now;
    inv.dueOn = _today.add(const Duration(days: 7));
    inv.payToken = 'demo${_ids * 7919 % 100000}${inv.id.hashCode.abs() % 1000}';
  }

  void _cancel(_Invoice inv) {
    if (inv.status != 'unpaid') {
      throw _Fail(409, 'invalid_status',
          inv.status == 'paid' ? 'A paid invoice cannot be cancelled.' : 'Only an unpaid invoice can be cancelled.');
    }
    if (inv.paidPaisa > 0) {
      throw _Fail(409, 'partly_paid',
          'Part of this invoice is paid, so it cannot be cancelled. If the goods came back, record a return instead.');
    }
    for (final l in inv.lines.where((l) => l.productId != null)) {
      _move(_product(l.productId!), l.quantity - l.returnedQuantity);
    }
    inv.status = 'cancelled';
    inv.cancelledAt = _now;
  }

  bool _payable(_Invoice inv) => inv.sale ? inv.status == 'unpaid' : inv.status == 'accepted';

  void _payCash(_Invoice inv, int? amount) {
    if (!_payable(inv)) {
      if (inv.status == 'paid') throw _Fail(409, 'already_paid', 'This bill is already paid.');
      throw _Fail(409, 'invalid_status', inv.sale ? 'Only an unpaid invoice can be paid.' : 'Only an accepted bill can be paid.');
    }
    final due = inv.amountDuePaisa;
    final pay = amount ?? due;
    if (pay <= 0 || pay > due) {
      throw _invalid('Enter an amount up to ${Fmt.paisa(due)}.', {'amountPaisa': 'At most $due'});
    }
    _settle(inv, pay, 'cash');
  }

  /// A payment came in (or went out, for a bill): the invoice is paid once nothing is owed.
  void _settle(_Invoice inv, int amount, String method) {
    final earlier = inv.paidPaisa;
    inv.paymentMethod = method;
    inv.paidPaisa += amount;
    final full = inv.amountDuePaisa <= 0;
    if (full) {
      inv.status = 'paid';
      inv.paidAt = _now;
    }
    final which = full && earlier == 0 ? '' : (full ? ' · final payment' : ' · part payment');
    final stocked = inv.lines.where((l) => l.stockQuantity != null).fold<int>(0, (a, l) => a + l.lineTotalPaisa);
    _txns.add(_Txn(
      _id('t'),
      inv.sale ? 'sale' : 'expense',
      '${inv.sale ? 'Invoice' : 'Bill'} ${inv.number} · ${inv.party.name}$which',
      inv.sale ? 'Sale' : 'Stock purchase',
      amount,
      _now,
      paymentMethod: method == 'esewa' ? 'eSewa' : 'Cash',
      invoiceId: inv.id,
      source: inv.sale ? 'invoice' : 'bill',
      costPaisa: inv.sale ? _costShare(amount, inv.costPaisa, inv.totalPaisa) : null,
      stockPaisa: inv.sale || inv.subtotalPaisa == 0 ? 0 : (amount * stocked / inv.subtotalPaisa).round(),
    ));
    if (method == 'esewa') {
      if (inv.sale) {
        _notify('invoice_paid', invoiceId: inv.id,
            args: {'customer': inv.party.name, 'amount': Fmt.paisa(amount), 'number': inv.number!});
      } else {
        _notify('bill_paid', invoiceId: inv.id, args: {'dealer': inv.party.name, 'amount': Fmt.paisa(amount)});
      }
    }
  }

  static int? _costShare(int amount, int? cost, int total) =>
      cost == null ? null : (total == 0 ? 0 : (cost * amount / total).round());

  Map<String, dynamic> _share(_Invoice inv, bool messenger) {
    if (inv.status == 'draft') throw _Fail(409, 'invalid_status', 'Issue the invoice before sharing it.');
    if (messenger && inv.party.phone == null) {
      throw _invalid('Add the customer\'s phone number to send it to the messenger.');
    }
    return {'text': _shareText(inv), 'payUrl': inv.payUrl, 'qrPngUrl': '${inv.payUrl}/qr.png'};
  }

  String _shareText(_Invoice inv) {
    final w = _Words();
    final cp = inv.party;
    final who = cp.name + (cp.phone == null ? '' : ' (${Fmt.phone(cp.phone!)})');
    if (inv.status == 'paid') {
      return [
        w('receipt', {'shop': _business['name'], 'number': inv.number}),
        if (cp.name != 'Cash customer') w('for', {'who': who}),
        for (final l in inv.lines)
          '${l.description}: ${L.digits(qtyText(l.quantity))} ${tr(l.unit)} × ${Fmt.paisa(l.ratePaisa)} = ${Fmt.paisa(l.lineTotalPaisa)}',
        if (inv.discountPaisa > 0) w('discount', {'amount': Fmt.paisa(inv.discountPaisa)}),
        w('total', {'amount': Fmt.paisa(inv.totalPaisa - inv.returnedPaisa)}),
        w(inv.paymentMethod == 'esewa' ? 'paid_esewa' : 'paid_cash',
            {'on': inv.paidAt == null ? '' : w('on', {'day': Fmt.date(inv.paidAt!)})}),
      ].join('\n');
    }
    return [
      w('bill', {'shop': _business['name'], 'number': inv.number}),
      w('for', {'who': who}),
      if (inv.paidPaisa > 0)
        w('total_paid', {'total': Fmt.paisa(inv.totalPaisa - inv.returnedPaisa), 'paid': Fmt.paisa(inv.paidPaisa)}),
      w('to_pay', {'amount': Fmt.paisa(inv.amountDuePaisa)}),
      w('pay_esewa', {'url': inv.payUrl}),
    ].join('\n');
  }

  Map<String, dynamic> _return(_Invoice inv, Map<String, dynamic> j) {
    final what = inv.sale ? 'invoice' : 'bill';
    final returnable = inv.sale ? const {'unpaid', 'paid'} : const {'accepted', 'paid'};
    if (!returnable.contains(inv.status)) {
      if (inv.status == 'returned') throw _Fail(409, 'invalid_status', 'Everything on this $what was already returned.');
      throw _Fail(409, 'invalid_status',
          inv.sale ? 'Only an issued invoice, paid or not, can take a return.' : 'Only an accepted or paid bill can take a return.');
    }
    final wanted = <_Line, num>{};
    for (final raw in (j['lines'] as List? ?? const [])) {
      final r = (raw as Map).cast<String, dynamic>();
      final line = inv.lines.where((l) => l.id == r['lineId']).firstOrNull ??
          (throw _invalid('A line on the $what was not found.'));
      wanted[line] = (wanted[line] ?? 0) + (_qty(r['quantity']) ?? 0);
    }
    if (wanted.isEmpty) throw _invalid('Choose what came back.');
    for (final e in wanted.entries) {
      final left = e.key.quantity - e.key.returnedQuantity;
      if (e.value > left) {
        final unit = e.key.unit == 'pcs' ? '' : ' ${e.key.unit}';
        throw _invalid('Only ${qtyText(left)}$unit of ${e.key.description} can still be returned.');
      }
    }
    final amounts = {for (final e in wanted.entries) e.key: (e.key.lineTotalPaisa * e.value / e.key.quantity).round()};
    final share = amounts.values.fold<int>(0, (a, v) => a + v);
    final leftToReturn = inv.totalPaisa - inv.returnedPaisa;
    final everything = inv.lines.every((l) => l.returnedQuantity + (wanted[l] ?? 0) == l.quantity);
    final amount = everything
        ? leftToReturn
        : (inv.subtotalPaisa == 0 ? 0 : min((share * inv.totalPaisa / inv.subtotalPaisa).round(), leftToReturn));
    final refund = max(0, inv.paidPaisa - (inv.totalPaisa - inv.returnedPaisa - amount));
    final method = j['refundMethod'] as String?;
    if (refund > 0 && method == null) {
      throw _invalid('Say how the money went back: Cash or eSewa.', {'refundMethod': 'Cash or eSewa'});
    }
    final dbMethod = refund > 0 ? (method == 'eSewa' ? 'esewa' : 'cash') : 'none';
    for (final e in wanted.entries) {
      final l = e.key;
      if (l.productId == null) continue;
      if (inv.sale) {
        _move(_product(l.productId!), e.value);
      } else if (l.stockQuantity != null) {
        _move(_product(l.productId!), -roundQty(l.stockQuantity! * e.value / l.quantity)!);
      }
      l.returnedQuantity = roundQty(l.returnedQuantity + e.value)!;
    }
    for (final l in wanted.keys.where((l) => l.productId == null)) {
      l.returnedQuantity = roundQty(l.returnedQuantity + wanted[l]!)!;
    }
    final record = _Return(_id('r'), amount, dbMethod, (j['reason'] as String?)?.trim(), _now,
        [for (final e in wanted.entries) (e.key, e.value, amounts[e.key]!)]);
    inv.returns.add(record);
    inv.returnedPaisa += amount;
    inv.paidPaisa -= refund;
    if (refund > 0) {
      _txns.add(_Txn(
        _id('t'),
        inv.sale ? 'sale' : 'expense',
        inv.sale ? 'Return on ${inv.number} · ${inv.party.name}' : 'Return to ${inv.party.name} · ${inv.number}',
        inv.sale ? 'Return' : 'Stock return',
        -refund,
        _now,
        paymentMethod: dbMethod == 'esewa' ? 'eSewa' : 'Cash',
        invoiceId: inv.id,
        source: 'return',
        costPaisa: inv.sale ? _costShare(-refund, inv.costPaisa, inv.totalPaisa) : null,
        stockPaisa: inv.sale ? 0 : -refund,
      ));
    }
    if (inv.lines.every((l) => l.returnedQuantity == l.quantity)) {
      inv.status = 'returned';
    } else if (inv.status != 'paid' && inv.paidPaisa > 0 && inv.amountDuePaisa <= 0) {
      inv.status = 'paid';
      inv.paidAt = _now;
    }
    String? text;
    if (inv.sale) {
      final items = [for (final e in wanted.entries) '${qtyText(e.value)} ${e.key.unit == 'pcs' ? '' : '${e.key.unit} '}${e.key.description}'.replaceAll('  ', ' ')].join(', ');
      text = [
        '${_business['name']} — Return on ${inv.number}',
        'For: ${inv.party.name}',
        'Returned: $items',
        if (dbMethod == 'none')
          inv.amountDuePaisa > 0
              ? 'Amount to pay is now ${Fmt.paisa(inv.amountDuePaisa)}\nPay with eSewa: ${inv.payUrl}'
              : 'Nothing is left to pay on this invoice.'
        else
          'Refunded: ${Fmt.paisa(refund)} by ${dbMethod == 'esewa' ? 'eSewa' : 'cash'}',
        'Thank you.',
      ].join('\n');
    }
    return {
      'invoice': _invoiceJson(inv),
      'returnRecord': record.json(),
      'messageText': text,
      'customerMessaged': inv.sale && inv.party.phone != null,
    };
  }

  Map<String, dynamic> _invoiceJson(_Invoice inv) {
    final party = {'id': inv.party.id, 'name': inv.party.name, 'phone': inv.party.phone};
    final matches = inv.status == 'pending' ? _matches(inv) : const <String, Map<String, dynamic>>{};
    return {
      'id': inv.id,
      'number': inv.number,
      'status': inv.status,
      'customer': inv.sale ? party : null,
      'dealer': inv.sale ? null : party,
      'lines': [
        for (final l in inv.lines)
          {
            'id': l.id,
            'productId': l.productId,
            'description': l.description,
            'quantity': qtyText(l.quantity),
            'unit': l.unit,
            'ratePaisa': l.ratePaisa,
            'lineTotalPaisa': l.lineTotalPaisa,
            'match': matches[l.id],
            'acceptAction': l.acceptAction,
            'stockQuantity': l.stockQuantity == null ? null : qtyText(l.stockQuantity!),
            'returnedQuantity': qtyText(l.returnedQuantity),
          },
      ],
      'subtotalPaisa': inv.subtotalPaisa,
      'discount': switch (inv.discountType) {
        'percent' => {'type': 'percent', 'value': qtyText(inv.discountPercent!)},
        'amount' => {'type': 'amount', 'valuePaisa': inv.discountPaisa},
        _ => null,
      },
      'discountPaisa': inv.discountPaisa,
      'totalPaisa': inv.totalPaisa,
      'returnedPaisa': inv.returnedPaisa,
      'paidPaisa': inv.paidPaisa,
      'amountDuePaisa': inv.amountDuePaisa,
      'returns': [for (final r in inv.returns) r.json()],
      'note': inv.note == null || inv.note!.isEmpty ? null : inv.note,
      'issuedAt': inv.issuedAt?.toUtc().toIso8601String(),
      'dueOn': inv.sale && inv.dueOn != null ? _dayString(inv.dueOn!) : null,
      'overdueDays': inv.overdueDays(_today),
      'paidAt': inv.paidAt?.toUtc().toIso8601String(),
      'cancelledAt': inv.cancelledAt?.toUtc().toIso8601String(),
      'decidedAt': inv.decidedAt?.toUtc().toIso8601String(),
      'rejectReason': inv.rejectReason,
      'paymentMethod': inv.paymentMethod,
      'payUrl': inv.payUrl,
      'createdAt': inv.createdAt.toUtc().toIso8601String(),
    };
  }

  /// A product for each line of a pending bill: the one used before, else the same name, else a similar one.
  Map<String, Map<String, dynamic>> _matches(_Invoice bill) {
    final previous = <String, String>{};
    for (final other in _invoices.where((i) => !i.sale && i.party == bill.party && i != bill)) {
      for (final l in other.lines.where((l) => l.productId != null)) {
        previous[l.description.toLowerCase()] = l.productId!;
      }
    }
    Map<String, dynamic> m(_Product p, String reason) => {'productId': p.id, 'productName': p.name, 'reason': reason};
    final out = <String, Map<String, dynamic>>{};
    for (final l in bill.lines) {
      final name = l.description.toLowerCase().trim();
      final byId = _products.where((p) => p.id == (l.productId ?? previous[name])).firstOrNull;
      if (byId != null) {
        out[l.id] = m(byId, 'previous_bill');
        continue;
      }
      final same = _products.where((p) => p.name.toLowerCase() == name).firstOrNull;
      if (same != null) {
        out[l.id] = m(same, 'same_name');
        continue;
      }
      final similar = _products
          .where((p) => name.isNotEmpty && (p.name.toLowerCase().contains(name) || name.contains(p.name.toLowerCase())))
          .firstOrNull;
      if (similar != null) out[l.id] = m(similar, 'similar_name');
    }
    return out;
  }

  void _accept(_Invoice bill, Map<String, dynamic> j) {
    if (bill.status != 'pending') throw _Fail(409, 'invalid_status', 'This bill is already ${bill.status}.');
    final actions = {
      for (final raw in (j['lines'] as List? ?? const [])) ((raw as Map)['lineId'] as String): raw.cast<String, dynamic>(),
    };
    if (bill.lines.any((l) => !actions.containsKey(l.id))) {
      throw _invalid('Choose what to do with every line on the bill.', {'lines': 'Every line needs an action'});
    }
    final share = bill.subtotalPaisa == 0 ? 1.0 : bill.totalPaisa / bill.subtotalPaisa;
    for (final l in bill.lines) {
      final a = actions[l.id]!;
      l.acceptAction = a['action'] as String;
      if (l.acceptAction == 'no_stock') continue;
      _Product product;
      num quantity;
      if (l.acceptAction == 'add_to_product') {
        product = _product(a['productId'] as String);
        if (!product.tracksStock) throw _invalid('${product.name} does not track stock. Choose no_stock for this line.');
        final given = _qty(a['stockQuantity']);
        if (given == null && l.unit != product.unit) {
          throw _invalid('The bill counts ${l.description} in ${l.unit} but ${product.name} is counted in '
              '${product.unit}. Say how many ${product.unit} to add.');
        }
        quantity = given ?? l.quantity;
      } else {
        final name = ((a['name'] as String?) ?? l.description).trim();
        if (_products.any((p) => p.name.toLowerCase() == name.toLowerCase())) {
          throw _Fail(409, 'product_exists', 'You already have a product called $name. Add the stock to it instead.');
        }
        product = _Product(_id('p'), name, a['pricePaisa'] as int? ?? l.ratePaisa,
            unit: a['unit'] as String? ?? l.unit, low: _qty(a['lowStockThreshold']));
        _products.add(product);
        quantity = _qty(a['stockQuantity']) ?? l.quantity;
      }
      l.productId = product.id;
      l.stockQuantity = quantity;
      if (quantity > 0) _receive(product, quantity, (l.lineTotalPaisa * share / quantity).round());
      _move(product, quantity);
    }
    bill.status = 'accepted';
    bill.decidedAt = _now;
    final order = _orders.where((o) => o.billId == bill.id).firstOrNull;
    if (order != null) order.status = 'billed';
  }

  void _reject(_Invoice bill, String reason) {
    if (bill.status != 'pending') throw _Fail(409, 'invalid_status', 'This bill is already ${bill.status}.');
    if (reason.isEmpty) throw _invalid('Say why.', {'reason': 'Required'});
    bill.status = 'rejected';
    bill.rejectReason = reason;
    bill.decidedAt = _now;
  }

  Map<String, dynamic> _startEsewa(_Invoice bill) {
    if (!_payable(bill)) throw _Fail(409, 'invalid_status', 'Only an accepted bill can be paid.');
    final p = _Payment(_id('pay'), bill.id, bill.amountDuePaisa, _now);
    _payments[p.id] = p;
    return {'paymentId': p.id, 'flow': 'epay', 'checkoutUrl': 'bizable-demo://esewa/${p.id}'};
  }

  /// The pretend eSewa answered a bill payment: paid ([ok]) or not.
  void completeEsewa(String paymentId, {bool ok = true}) {
    final p = _payments[paymentId];
    if (p == null || p.status != 'initiated') return;
    final bill = _invoices.firstWhere((i) => i.id == p.invoiceId);
    if (ok && _payable(bill)) {
      _settle(bill, min(p.amountPaisa, bill.amountDuePaisa), 'esewa');
      p.status = 'complete';
      p.completedAt = _now;
    } else {
      p.status = 'canceled';
    }
    _changed();
  }

  /// The customer opened the pay link and paid what they owe with eSewa.
  void customerPaysEsewa(String invoiceId) {
    final inv = _invoices.where((i) => i.id == invoiceId && i.sale).firstOrNull;
    if (inv == null || !_payable(inv)) return;
    _settle(inv, inv.amountDuePaisa, 'esewa');
    _changed();
  }

  void _changed() {
    if (!_changes.isClosed) _changes.add(null);
  }

  // ---- customers, credit and the dashboard ----

  _Party _customer(String id) =>
      _parties.where((p) => p.id == id && !p.dealer).firstOrNull ?? (throw _notFound('customer'));

  Iterable<_Invoice> _unpaidOf(_Party c) => _invoices.where((i) => i.sale && i.party == c && i.status == 'unpaid');

  Map<String, dynamic> _customerJson(_Party c) {
    final unpaid = _unpaidOf(c);
    return {
      'id': c.id,
      'name': c.name,
      'phone': c.phone,
      'unpaidPaisa': unpaid.fold<int>(0, (a, i) => a + i.amountDuePaisa),
      'overduePaisa': unpaid.where((i) => i.overdueDays(_today) > 0).fold<int>(0, (a, i) => a + i.amountDuePaisa),
      'invoiceCount': unpaid.length,
    };
  }

  List<Map<String, dynamic>> _owing() {
    final list = [
      for (final c in _parties.where((p) => !p.dealer)) _customerJson(c),
    ].where((c) => (c['unpaidPaisa'] as int) > 0).toList()
      ..sort((a, b) => (b['unpaidPaisa'] as int).compareTo(a['unpaidPaisa'] as int));
    return list;
  }

  Map<String, dynamic> _statement(_Party c) {
    final json = _customerJson(c);
    final bills = _invoices.where((i) => i.sale && i.party == c && i.status != 'draft' && i.status != 'cancelled').toList()
      ..sort((a, b) => b.date.compareTo(a.date));
    final ids = {for (final i in bills) i.id: i.number};
    final paid = _txns.where((t) => ids.containsKey(t.invoiceId)).toList()
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return {
      'customer': json,
      'balancePaisa': json['unpaidPaisa'],
      'overduePaisa': json['overduePaisa'],
      'bills': [
        for (final i in bills)
          {
            'id': i.id,
            'number': i.number,
            'issuedAt': i.issuedAt?.toUtc().toIso8601String(),
            'status': i.status,
            'totalPaisa': i.totalPaisa,
            'returnedPaisa': i.returnedPaisa,
            'paidPaisa': i.paidPaisa,
            'amountDuePaisa': i.status == 'unpaid' ? i.amountDuePaisa : 0,
            'dueOn': i.dueOn == null ? null : _dayString(i.dueOn!),
            'overdueDays': i.overdueDays(_today),
          },
      ],
      'payments': [
        for (final t in paid)
          {
            'occurredAt': t.occurredAt.toUtc().toIso8601String(),
            'amountPaisa': t.amountPaisa,
            'method': t.paymentMethod,
            'invoiceNumber': ids[t.invoiceId],
          },
      ],
    };
  }

  Map<String, dynamic> _payToward(_Party c, int amount, {String method = 'cash'}) {
    final owed = _unpaidOf(c).fold<int>(0, (a, i) => a + i.amountDuePaisa);
    if (amount <= 0) throw _invalid('Enter the amount paid.', {'amountPaisa': 'Must be above zero'});
    if (amount > owed) {
      throw _invalid('${c.name} owes ${Fmt.paisa(owed)}. Enter that or less.', {'amountPaisa': 'At most $owed'});
    }
    var left = amount;
    for (final inv in _unpaidOf(c).toList()..sort((a, b) => a.date.compareTo(b.date))) {
      if (left <= 0) break;
      final part = min(left, inv.amountDuePaisa);
      if (part > 0) _settle(inv, part, method);
      left -= part;
    }
    return _statement(c);
  }

  Map<String, dynamic> _reminder(_Party c) {
    final owing = _unpaidOf(c).where((i) => i.amountDuePaisa > 0).toList()..sort((a, b) => a.date.compareTo(b.date));
    if (owing.isEmpty) throw _Fail(409, 'nothing_owed', '${c.name} does not owe anything.');
    final w = _Words();
    final balance = owing.fold<int>(0, (a, i) => a + i.amountDuePaisa);
    final text = [
      w('greeting', {'name': c.name}),
      w('reminder', {'shop': _business['name'], 'amount': Fmt.paisa(balance)}),
      for (final i in owing)
        '• ${i.number}: ${Fmt.paisa(i.amountDuePaisa)}'
            '${i.dueOn == null ? '' : w(i.overdueDays(_today) > 0 ? 'was_due' : 'due', {'day': Fmt.dayMonth(i.dueOn!)})}'
            '${w('pay_link', {'url': i.payUrl})}',
      w('reminder_end'),
    ].join('\n');
    return {'text': text, 'balancePaisa': balance};
  }

  Map<String, dynamic> _dashboard() {
    final unpaid = _invoices.where((i) => i.sale && i.status == 'unpaid' && i.amountDuePaisa > 0);
    final overdue = unpaid.where((i) => i.overdueDays(_today) > 0);
    final bills = _invoices.where((i) => !i.sale && i.status == 'accepted');
    return {
      'toCollect': {
        'amountPaisa': unpaid.fold<int>(0, (a, i) => a + i.amountDuePaisa),
        'invoiceCount': unpaid.length,
        'overduePaisa': overdue.fold<int>(0, (a, i) => a + i.amountDuePaisa),
        'overdueCustomers': overdue.map((i) => i.party).toSet().length,
      },
      'toPay': {
        'amountPaisa': bills.fold<int>(0, (a, i) => a + i.amountDuePaisa),
        'billCount': bills.length,
      },
    };
  }

  /// Profit per product: typed-in sales and invoice lines, from [from] to [to] (days, inclusive).
  /// Advice for the demo shop, worked out here from its own figures (the real server asks
  /// an AI model). Marked "demo" so the app says where it came from.
  Map<String, dynamic> _insights(Map<String, dynamic> body) {
    final ne = body['language'] == 'ne';
    String t(String en, String np) => ne ? np : en;
    final from = _today.subtract(const Duration(days: 89));
    String day(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final rows = (_productReport(day(from), day(_today))['products'] as List).cast<Map<String, dynamic>>();
    final recent = _txns.where((x) => !x.occurredAt.isBefore(from));
    final sales = recent.where((x) => x.type == 'sale').fold<int>(0, (a, x) => a + x.amountPaisa);
    final cost = recent.where((x) => x.type == 'sale').fold<int>(0, (a, x) => a + (x.costPaisa ?? 0));
    final running = recent
        .where((x) => x.type == 'expense' && x.productId == null)
        .fold<int>(0, (a, x) => a + x.amountPaisa);
    final profit = sales - cost - running;
    final keep = sales == 0 ? 0 : (profit * 100 / sales).round();
    final earners = rows.where((r) => (r['profitPaisa'] as int? ?? 0) > 0).toList()
      ..sort((a, b) => (b['profitPaisa'] as int).compareTo(a['profitPaisa'] as int));
    final soldIds = {for (final r in rows) r['productId']};
    final low = _products.where((p) => p.tracksStock && p.low != null && p.stock <= p.low!).toList();
    final slow = _products.where((p) => p.tracksStock && p.stock > 0 && !soldIds.contains(p.id)).toList();
    final collect = (_dashboard()['toCollect'] as Map).cast<String, dynamic>();
    final overdue = collect['overduePaisa'] as int;
    final top = earners.firstOrNull;
    final insights = [
      if (top != null)
        {
          'kind': 'growth', 'priority': 1,
          'title': t('${top['name']} earns you the most', '${top['name']} ले सबैभन्दा धेरै कमाउँछ'),
          'detail': t('It made ${Fmt.paisa(top['profitPaisa'] as int)} profit in 90 days.',
              '९० दिनमा ${Fmt.paisa(top['profitPaisa'] as int)} नाफा भयो।'),
          'action': t('Keep it in stock and put it at the front, where tourists see it first.',
              'यसलाई सधैँ स्टकमा राख्नुहोस् र पर्यटकले पहिले देख्ने ठाउँमा राख्नुहोस्।'),
          'impact': t('Fewer lost sales of your best earner.', 'धेरै कमाउने सामानको बिक्री नछुट्ने।'),
        },
      if (low.isNotEmpty)
        {
          'kind': 'stock', 'priority': 1,
          'title': t('Order before you run out', 'सकिनुअघि मगाउनुहोस्'),
          'detail': low.take(4).map((p) => p.name).join(', '),
          'action': t('Order these from your dealer this week.', 'यो हप्ता डिलरबाट मगाउनुहोस्।'),
          'impact': t('No empty shelf when customers ask.', 'ग्राहकले माग्दा सामान हुने।'),
        },
      if (overdue > 0)
        {
          'kind': 'cash', 'priority': 1,
          'title': t('Money overdue', 'म्याद नाघेको पैसा'),
          'detail': t('${Fmt.paisa(overdue)} is past its due date.', '${Fmt.paisa(overdue)} को म्याद नाघेको छ।'),
          'action': t('Send a reminder with the eSewa pay link from Who owes you.',
              'उधारोबाट eSewa भुक्तानी लिङ्कसहित सम्झना पठाउनुहोस्।'),
          'impact': t('Cash back in the shop sooner.', 'नगद चाँडो पसलमा।'),
        },
      if (slow.isNotEmpty)
        {
          'kind': 'stock', 'priority': 2,
          'title': t('Stock that is not selling', 'नबिकेको स्टक'),
          'detail': t('${slow.take(3).map((p) => p.name).join(', ')}: not sold in 90 days.',
              '${slow.take(3).map((p) => p.name).join(', ')}: ९० दिनमा बिकेन।'),
          'action': t('Offer them with a best seller as a gift set before the festival season.',
              'चाडपर्वअघि धेरै बिक्ने सामानसँग उपहार सेटका रूपमा बेच्नुहोस्।'),
          'impact': t('Money tied up in stock comes back as cash.', 'स्टकमा अड्किएको पैसा नगद बन्ने।'),
        },
      {
        'kind': 'pricing', 'priority': 2,
        'title': t('Profit per sale', 'हरेक बिक्रीको नाफा'),
        'detail': t('You keep $keep% of sales as profit.', 'बिक्रीको $keep% नाफा।'),
        'action': t('Raise the price a little on items that sell out fastest.', 'छिटो सकिने सामानको मूल्य अलिकति बढाउनुहोस्।'),
        'impact': t('Each 5% on price is 5% more of every sale kept.', 'मूल्यमा ५% ले हरेक बिक्रीमा ५% बढी नाफा।'),
      },
    ];
    return {
      'source': 'rules',
      'note': 'demo',
      'generatedAt': _now.toIso8601String(),
      'language': ne ? 'ne' : 'en',
      'summary': t('In 90 days you sold ${Fmt.paisa(sales)} and kept ${Fmt.paisa(profit)} ($keep%) as profit.',
          '९० दिनमा ${Fmt.paisa(sales)} बिक्री र ${Fmt.paisa(profit)} ($keep%) नाफा।'),
      'health': keep < 5 ? 'act' : (keep < 15 || low.isNotEmpty ? 'watch' : 'good'),
      'insights': insights.take(5).toList(),
      'facts': [
        {'key': 'keep', 'label': t('You keep', 'नाफा'), 'value': Fmt.paisa(profit),
          'note': t('$keep% of sales as profit (90 days)', 'बिक्रीको $keep% नाफा (९० दिन)')},
        if (top != null)
          {'key': 'top', 'label': t('Earns the most', 'धेरै कमाउने'), 'value': top['name'],
            'note': t('${Fmt.paisa(top['profitPaisa'] as int)} profit in 90 days', '९० दिनमा ${Fmt.paisa(top['profitPaisa'] as int)} नाफा')},
        if (low.isNotEmpty)
          {'key': 'low', 'label': t('Running low', 'सकिन लागेको'), 'value': low.take(4).map((p) => p.name).join(', '),
            'note': t('order soon', 'चाँडै मगाउनुहोस्')},
        if ((collect['amountPaisa'] as int) > 0)
          {'key': 'collect', 'label': t('Waiting to be paid', 'उठ्न बाँकी'), 'value': Fmt.paisa(collect['amountPaisa'] as int),
            'note': t('${collect['invoiceCount']} unpaid invoices, ${Fmt.paisa(overdue)} overdue',
                '${collect['invoiceCount']} नतिरेका बिल, ${Fmt.paisa(overdue)} म्याद नाघेको')},
      ],
    };
  }

  Map<String, dynamic> _productReport(String? from, String? to) {
    final start = from == null ? DateTime(2000) : DateTime.parse(from);
    final end = to == null ? _now : DateTime.parse(to).add(const Duration(days: 1));
    bool inRange(DateTime t) => !t.isBefore(start) && t.isBefore(end);
    final rows = <String, ({num qty, int revenue, int? profit})>{};
    void add(String productId, num qty, int revenue, int? cost) {
      final r = rows[productId] ?? (qty: 0, revenue: 0, profit: 0);
      rows[productId] = (
        qty: r.qty + qty,
        revenue: r.revenue + revenue,
        profit: r.profit == null || cost == null ? null : r.profit! + revenue - cost,
      );
    }

    for (final t in _txns.where((t) => t.type == 'sale' && t.productId != null && inRange(t.occurredAt))) {
      add(t.productId!, t.quantity ?? 0, t.amountPaisa, t.costPaisa);
    }
    for (final inv in _invoices.where((i) => i.sale && i.issuedAt != null && inRange(i.issuedAt!) &&
        const {'unpaid', 'paid', 'returned'}.contains(i.status))) {
      final share = inv.subtotalPaisa == 0 ? 0 : inv.totalPaisa / inv.subtotalPaisa;
      for (final l in inv.lines.where((l) => l.productId != null)) {
        final qty = l.quantity - l.returnedQuantity;
        if (qty <= 0) continue;
        final revenue = (l.lineTotalPaisa * qty / l.quantity * share).round();
        final p = _products.where((p) => p.id == l.productId).firstOrNull;
        final cost = p != null && !p.tracksStock ? 0 : (l.unitCostPaisa == null ? null : (qty * l.unitCostPaisa!).round());
        add(l.productId!, qty, revenue, cost);
      }
    }
    final list = [
      for (final e in rows.entries)
        if (_products.any((p) => p.id == e.key))
          () {
            final p = _products.firstWhere((p) => p.id == e.key);
            return {
              'productId': p.id,
              'name': p.name,
              'unit': p.unit,
              'quantitySold': qtyText(e.value.qty),
              'revenuePaisa': e.value.revenue,
              'profitPaisa': e.value.profit,
              'marginPct': e.value.profit == null || e.value.revenue == 0
                  ? null
                  : (e.value.profit! * 1000 / e.value.revenue).round() / 10,
            };
          }(),
    ]..sort((a, b) => ((b['profitPaisa'] as int?) ?? -1).compareTo((a['profitPaisa'] as int?) ?? -1));
    return {'products': list};
  }

  // ---- dealers and orders ----

  Map<String, dynamic> _dealerJson(_Party d) {
    final bills = _invoices.where((i) => !i.sale && i.party == d);
    final open = bills.where((i) => i.status == 'accepted');
    return {
      'id': d.id,
      'name': d.name,
      'phone': d.phone,
      'location': d.location,
      'category': d.category,
      'inPortal': true,
      'productIds': {for (final i in bills) for (final l in i.lines) ?l.productId}.toList(),
      'owedPaisa': open.fold<int>(0, (a, i) => a + i.amountDuePaisa),
      'openBills': open.length,
    };
  }

  _Order _order(Map<String, dynamic> j) {
    final dealer = _parties.where((p) => p.dealer && p.id == j['dealerId']).firstOrNull ?? (throw _notFound('dealer'));
    final product = j['productId'] == null ? null : _product(j['productId'] as String);
    final quantity = _qty(j['quantity']) ?? 0;
    if (quantity <= 0) throw _invalid('Say how many.', {'quantity': 'Must be above zero'});
    final o = _Order(
      _id('o'),
      dealer,
      product?.id,
      ((j['description'] as String?) ?? product?.name ?? '').trim(),
      quantity,
      product?.unit ?? j['unit'] as String? ?? 'pcs',
      (j['note'] as String?)?.trim(),
      _now,
    );
    _orders.add(o);
    // The dealer answers with a bill a few seconds later, as they would from the portal.
    _timers.add(Timer(dealerDelay, () => _dealerBills(o)));
    return o;
  }

  void _dealerBills(_Order o) {
    if (o.status != 'sent' || _changes.isClosed) return;
    final p = _products.where((p) => p.id == o.productId).firstOrNull;
    final rate = p?.costPaisa ?? ((p?.pricePaisa ?? 10000) * 0.6).round();
    final bill = _Invoice(_id('i'), sale: false, party: o.dealer, createdAt: _now, lines: [
      _Line(_id('l'), productId: p?.id, description: o.description, quantity: o.quantity, unit: o.unit, ratePaisa: rate),
    ])
      ..number = o.dealer.nextBillNumber()
      ..status = 'pending'
      ..note = 'For your order of ${qtyText(o.quantity)} ${o.unit} ${o.description}.';
    _sums(bill, null);
    _invoices.add(bill);
    o.status = 'billed';
    o.billId = bill.id;
    _notify('bill_received', invoiceId: bill.id, args: {'dealer': o.dealer.name, 'amount': Fmt.paisa(bill.totalPaisa)});
    _changed();
  }

  Map<String, dynamic> _orderJson(_Order o) {
    final amount = o.unit == 'pcs' ? '${qtyText(o.quantity)} pcs' : '${qtyText(o.quantity)} ${o.unit}';
    return {
      'id': o.id,
      'dealerId': o.dealer.id,
      'dealerName': o.dealer.name,
      'dealerPhone': o.dealer.phone,
      'productId': o.productId,
      'description': o.description,
      'quantity': qtyText(o.quantity),
      'unit': o.unit,
      'note': o.note,
      'status': o.status,
      'billId': o.billId,
      'inPortal': true,
      'messageText': [
        'Namaste ${o.dealer.name},',
        '${_business['name']} would like to order $amount of ${o.description}.',
        if (o.note != null && o.note!.isNotEmpty) o.note!,
        'Please send the bill. Thank you.',
      ].join('\n'),
      'createdAt': o.createdAt.toUtc().toIso8601String(),
    };
  }

  // ---- notifications and files ----

  static const _texts = {
    'invoice_paid': (
      ('Payment received', '{customer} paid {amount} for {number}.'),
      ('भुक्तानी प्राप्त भयो', '{customer} ले {number} को {amount} तिर्नुभयो।'),
    ),
    'bill_received': (
      ('New bill from {dealer}', 'New bill from {dealer}: {amount}.'),
      ('{dealer} बाट नयाँ बिल', '{dealer} बाट नयाँ बिल: {amount}।'),
    ),
    'bill_paid': (('Bill paid', 'You paid {dealer} {amount}.'), ('बिल तिरियो', 'तपाईंले {dealer} लाई {amount} तिर्नुभयो।')),
    'low_stock': (('Low stock', 'Only {stock} {unit} of {product} left.'), ('स्टक कम छ', '{product} अब {stock} {unit} मात्र बाँकी छ।')),
    'credit_overdue': (
      ('Overdue credit', 'Customers past their due date: {count}. {amount} still to collect.'),
      ('म्याद नाघेको उधारो', 'म्याद नाघेका ग्राहक: {count} जना। {amount} उठाउन बाँकी।'),
    ),
  };

  _Note _notify(String type, {String? invoiceId, String? productId, required Map<String, String> args, DateTime? at}) {
    final t = _texts[type]!;
    final (title, body) = _prefs['language'] == 'ne' ? t.$2 : t.$1;
    String fill(String s) => args.entries.fold(s, (s, e) => s.replaceAll('{${e.key}}', e.value));
    final n = _Note(_id('n'), type, fill(title), fill(body), at ?? _now, invoiceId: invoiceId, productId: productId);
    _notes.add(n);
    return n;
  }

  Map<String, dynamic> _export(String kind) {
    String cell(Object? v) {
      final s = '${v ?? ''}';
      return s.contains(RegExp(r'[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }

    String row(List<Object?> cells) => cells.map(cell).join(',');
    final day = _dayString(_today);
    if (kind == 'products') {
      final rows = [
        row(['name', 'price', 'cost_price', 'unit', 'stock', 'low_stock_threshold', 'tracks_stock']),
        for (final p in _products)
          row([p.name, p.pricePaisa / 100, p.costPaisa == null ? null : p.costPaisa! / 100, p.unit,
            p.tracksStock ? qtyText(p.stock) : null, p.low == null ? null : qtyText(p.low!), p.tracksStock]),
      ];
      return {'filename': 'bizable-products-$day.csv', 'csv': rows.join('\n'), 'rows': rows.length - 1};
    }
    final list = [..._txns]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final rows = [
      row(['date', 'type', 'description', 'category', 'amount', 'quantity', 'unit', 'payment_method']),
      for (final t in list)
        row([t.occurredAt.toIso8601String(), t.type, t.description, t.category, t.amountPaisa / 100,
          t.quantity == null ? null : qtyText(t.quantity!), t.unit, t.paymentMethod]),
    ];
    return {'filename': 'bizable-records-$day.csv', 'csv': rows.join('\n'), 'rows': rows.length - 1};
  }
}

// ---- errors ----

class _Fail implements Exception {
  _Fail(this.status, this.code, this.message, [this.fields = const {}]);

  final int status;
  final String code;
  final String message;
  final Map<String, String> fields;
}

_Fail _notFound(String what) => _Fail(404, 'not_found', 'That $what was not found.');

_Fail _invalid(String message, [Map<String, String> fields = const {}]) =>
    _Fail(422, 'validation_failed', message, fields);

/// Messages the owner sends customers, in the app's language.
class _Words {
  static const _en = {
    'greeting': 'Namaste {name},',
    'reminder': 'A friendly reminder from {shop}: {amount} is still due.',
    'due': ', due {day}',
    'was_due': ', was due {day}',
    'pay_link': ' (pay: {url})',
    'reminder_end': 'You can pay with eSewa using the links, or in cash at the shop. Thank you!',
    'bill': '{shop} — Bill {number}',
    'receipt': '{shop} — Receipt {number}',
    'for': 'For: {who}',
    'total_paid': 'Total: {total}, paid so far: {paid}',
    'to_pay': 'Amount to pay: {amount}',
    'pay_esewa': 'Pay with eSewa: {url}',
    'discount': 'Discount: − {amount}',
    'total': 'Total: {amount}',
    'paid_cash': 'Paid in cash{on}. Thank you!',
    'paid_esewa': 'Paid in eSewa{on}. Thank you!',
    'on': ' on {day}',
  };
  static const _ne = {
    'greeting': 'नमस्ते {name},',
    'reminder': '{shop} बाट सम्झना: {amount} तिर्न बाँकी छ।',
    'due': ', म्याद {day}',
    'was_due': ', म्याद {day} मा सकियो',
    'pay_link': ' (तिर्न: {url})',
    'reminder_end': 'लिङ्कबाट eSewa मा, वा पसलमा नगद तिर्न सक्नुहुन्छ। धन्यवाद!',
    'bill': '{shop} — बिल {number}',
    'receipt': '{shop} — रसिद {number}',
    'for': 'ग्राहक: {who}',
    'total_paid': 'जम्मा: {total}, तिरिसकेको: {paid}',
    'to_pay': 'तिर्न बाँकी: {amount}',
    'pay_esewa': 'eSewa बाट तिर्नुहोस्: {url}',
    'discount': 'छुट: − {amount}',
    'total': 'जम्मा: {amount}',
    'paid_cash': 'नगद तिरियो{on}। धन्यवाद!',
    'paid_esewa': 'eSewa बाट तिरियो{on}। धन्यवाद!',
    'on': ' ({day})',
  };

  String call(String key, [Map<String, Object?> args = const {}]) =>
      args.entries.fold((L.nepali ? _ne : _en)[key]!, (s, e) => s.replaceAll('{${e.key}}', '${e.value ?? ''}'));
}

extension<T> on List<T> {
  T addAnd(T item) {
    add(item);
    return item;
  }
}
