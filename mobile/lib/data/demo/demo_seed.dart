part of 'demo_server.dart';

// ---- what the demo server keeps ----

class _Product {
  _Product(this.id, this.name, this.pricePaisa, {this.costPaisa, this.unit = 'pcs', this.tracksStock = true, this.stock = 0, this.low});

  final String id;
  String name;
  int pricePaisa;
  int? costPaisa;
  String unit;
  bool tracksStock;
  num stock;
  num? low;
}

class _Txn {
  _Txn(
    this.id,
    this.type,
    this.description,
    this.category,
    this.amountPaisa,
    this.occurredAt, {
    this.quantity,
    this.unit,
    this.unitPricePaisa,
    this.paymentMethod,
    this.productId,
    this.invoiceId,
    this.source = 'manual',
    this.costPaisa,
    this.stockPaisa = 0,
  });

  final String id;
  final String type;
  final String description;
  final String category;
  final int amountPaisa;
  final DateTime occurredAt;
  final num? quantity;
  final String? unit;
  final int? unitPricePaisa;
  final String? paymentMethod;
  final String? productId;
  final String? invoiceId;
  final String source;
  final int? costPaisa;
  final int stockPaisa;

  Map<String, dynamic> json() => {
    'id': id,
    'type': type,
    'description': description,
    'category': category,
    'amountPaisa': amountPaisa,
    'occurredAt': occurredAt.toUtc().toIso8601String(),
    'quantity': quantity == null ? null : qtyText(quantity!),
    'unit': unit,
    'unitPricePaisa': unitPricePaisa,
    'paymentMethod': paymentMethod,
    'productId': productId,
    'invoiceId': invoiceId,
    'source': source,
    'costPaisa': costPaisa,
    'stockPaisa': stockPaisa,
    'createdAt': occurredAt.toUtc().toIso8601String(),
  };
}

/// A customer, or a dealer when [code] is set.
class _Party {
  _Party(this.id, this.name, {this.phone, this.code, this.location, this.category, this.billSeq = 0});

  final String id;
  String name;
  final String? phone;
  final String? code;
  final String? location;
  final String? category;
  int billSeq;

  bool get dealer => code != null;

  String nextBillNumber() => '$code-${(++billSeq).toString().padLeft(4, '0')}';
}

class _Line {
  _Line(this.id, {this.productId, required this.description, required this.quantity, required this.unit, required this.ratePaisa})
    : lineTotalPaisa = (quantity * ratePaisa).round();

  final String id;
  String? productId;
  final String description;
  final num quantity;
  final String unit;
  final int ratePaisa;
  final int lineTotalPaisa;
  num returnedQuantity = 0;
  String? acceptAction;

  /// Bills: how much went into stock, in the product's unit.
  num? stockQuantity;

  /// Invoices: what one unit cost the shop when it was sold.
  int? unitCostPaisa;
}

class _Invoice {
  _Invoice(this.id, {required this.sale, required this.party, required this.lines, required this.createdAt});

  final String id;

  /// A sale invoice; otherwise a dealer's bill.
  final bool sale;
  final _Party party;
  final List<_Line> lines;
  final DateTime createdAt;
  String? number;
  String status = 'draft';
  int subtotalPaisa = 0;
  String? discountType;
  num? discountPercent;
  int discountPaisa = 0;
  int totalPaisa = 0;
  int returnedPaisa = 0;
  int paidPaisa = 0;
  int? costPaisa;
  String? note;
  DateTime? issuedAt;
  DateTime? dueOn;
  DateTime? paidAt;
  DateTime? cancelledAt;
  DateTime? decidedAt;
  String? rejectReason;
  String? paymentMethod;
  String? payToken;
  final returns = <_Return>[];

  int get amountDuePaisa => totalPaisa - returnedPaisa - paidPaisa;
  DateTime get date => issuedAt ?? createdAt;
  String? get payUrl => payToken == null ? null : '${DemoServer.payBase}/$payToken';

  int overdueDays(DateTime today) {
    if (!sale || status != 'unpaid' || dueOn == null || amountDuePaisa <= 0) return 0;
    return max(today.difference(dueOn!).inDays, 0);
  }
}

class _Return {
  _Return(this.id, this.amountPaisa, this.refundMethod, this.reason, this.createdAt, this.lines);

  final String id;
  final int amountPaisa;
  final String refundMethod;
  final String? reason;
  final DateTime createdAt;
  final List<(_Line, num, int)> lines;

  Map<String, dynamic> json() => {
    'id': id,
    'amountPaisa': amountPaisa,
    'refundMethod': refundMethod,
    'reason': reason == null || reason!.isEmpty ? null : reason,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'lines': [
      for (final (line, quantity, amount) in lines)
        {
          'lineId': line.id,
          'description': line.description,
          'quantity': qtyText(quantity),
          'unit': line.unit,
          'amountPaisa': amount,
        },
    ],
  };
}

class _Order {
  _Order(this.id, this.dealer, this.productId, this.description, this.quantity, this.unit, this.note, this.createdAt);

  final String id;
  final _Party dealer;
  final String? productId;
  final String description;
  final num quantity;
  final String unit;
  final String? note;
  final DateTime createdAt;
  String status = 'sent';
  String? billId;
}

class _Note {
  _Note(this.id, this.type, this.title, this.body, this.createdAt, {this.invoiceId, this.productId});

  final String id;
  final String type;
  final String title;
  final String body;
  final DateTime createdAt;
  final String? invoiceId;
  final String? productId;
  bool read = false;

  Map<String, dynamic> json() => {
    'id': id,
    'type': type,
    'title': title,
    'body': body,
    'read': read,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'invoiceId': invoiceId,
    'productId': productId,
  };
}

class _Payment {
  _Payment(this.id, this.invoiceId, this.amountPaisa, this.createdAt);

  final String id;
  final String invoiceId;
  final int amountPaisa;
  final DateTime createdAt;
  String status = 'initiated';
  DateTime? completedAt;

  Map<String, dynamic> json(_Invoice invoice) => {
    'id': id,
    'invoiceId': invoiceId,
    'provider': 'esewa',
    'status': status,
    'amountPaisa': amountPaisa,
    'invoiceStatus': invoice.status,
    'createdAt': createdAt.toUtc().toIso8601String(),
    'completedAt': completedAt?.toUtc().toIso8601String(),
  };
}

String _dayString(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

// ---- the sample shop ----

/// Sarita Handicrafts in Pokhara: six months of sales and purchases, cash and eSewa, products with
/// cost prices (two running low), customers who owe (one overdue), receipts and invoices, dealers'
/// bills (one waiting to be accepted, one still owed) and the notifications that came with them.
/// The same on every launch: history comes from a fixed seed.
void _seed(DemoServer s, DateTime now) {
  final today = DateTime(now.year, now.month, now.day);
  DateTime day(int ago, int hour, [int minute = 0]) =>
      today.subtract(Duration(days: ago)).add(Duration(hours: hour, minutes: minute));
  DateTime ago(int minutes) => now.subtract(Duration(minutes: minutes));

  s._prefs = {
    'language': 'en',
    'highContrast': false,
    'voiceAssisted': false,
    'simplified': false,
    'reducedMotion': false,
    'textSize': 100,
    'speechRate': 1.0,
    'onboardingCompleted': false,
    'calendar': 'bs',
  };

  final tote = _Product('p-tote', 'Dhaka tote bag', 80000, costPaisa: 48000, stock: 3, low: 5);
  final sleeve = _Product('p-sleeve', 'Felt laptop sleeve', 180000, costPaisa: 110000, stock: 18, low: 4);
  final purse = _Product('p-purse', 'Woven coin purse', 55000, costPaisa: 30000, stock: 9, low: 5);
  final journal = _Product('p-journal', 'Lokta paper journal', 65000, costPaisa: 38000, stock: 2, low: 4);
  final shawl = _Product('p-shawl', 'Pashmina shawl', 450000, costPaisa: 290000, stock: 6, low: 2);
  final bowl = _Product('p-bowl', 'Singing bowl (small)', 220000, costPaisa: 130000, stock: 5, low: 2);
  final garland = _Product('p-garland', 'Felt ball garland', 35000, costPaisa: 18000, stock: 24, low: 6);
  final wrap = _Product('p-wrap', 'Gift wrapping', 10000, unit: 'job', tracksStock: false);
  s._products.addAll([tote, sleeve, purse, journal, shawl, bowl, garland, wrap]);

  final hari = _Party('c-hari', 'Hari Gurung', phone: '+9779841234567');
  final maya = _Party('c-maya', 'Maya Thapa', phone: '+9779812345678');
  final sita = _Party('c-sita', 'Sita Rai', phone: '+9779801122334');
  final cash = _Party('c-cash', 'Cash customer');
  final felt = _Party('d-felt', 'Himal Craft Supplies',
      phone: '+9779807654321', code: 'HC', location: 'Pokhara', category: 'Craft materials', billSeq: 12);
  final paper = _Party('d-paper', 'Lokta Paper Udyog',
      phone: '+9779841098765', code: 'LPU', location: 'Bhaktapur', category: 'Handmade paper', billSeq: 7);
  s._parties.addAll([hari, maya, sita, cash, felt, paper]);

  var n = 0;
  String id(String prefix) => '$prefix-s${++n}';

  void sale(_Product p, num qty, DateTime at, String method) => s._txns.add(_Txn(
    id('t'),
    'sale',
    '${qtyText(qty)} × ${p.name}',
    'Sale',
    (qty * p.pricePaisa).round(),
    at,
    quantity: qty,
    unit: p.unit,
    unitPricePaisa: p.pricePaisa,
    paymentMethod: method,
    productId: p.id,
    costPaisa: p.tracksStock ? (qty * p.costPaisa!).round() : 0,
  ));

  void spend(String what, String category, int paisa, DateTime at, {_Product? stocked, num? qty}) => s._txns.add(_Txn(
    id('t'),
    'expense',
    what,
    category,
    paisa,
    at,
    quantity: qty,
    unit: stocked?.unit,
    unitPricePaisa: qty == null ? null : (paisa / qty).round(),
    paymentMethod: 'Cash',
    productId: stocked?.id,
    stockPaisa: stocked == null ? 0 : paisa,
  ));

  // Six months of history, busier as the months go by.
  final random = Random(42);
  final popular = [tote, tote, tote, sleeve, purse, purse, journal, garland, garland, shawl, bowl, wrap];
  final start = DateTime(now.year, now.month - 5);
  for (var d = start; d.isBefore(today); d = DateTime(d.year, d.month, d.day + 1)) {
    final month = (d.year - start.year) * 12 + d.month - start.month;
    final open = d.weekday != DateTime.saturday || random.nextDouble() < 0.4;
    if (open) {
      final count = 1 + (random.nextDouble() < 0.3 + 0.08 * month ? 1 : 0) + (random.nextDouble() < 0.15 ? 1 : 0);
      for (var i = 0; i < count; i++) {
        final p = popular[random.nextInt(popular.length)];
        final qty = p == shawl || p == bowl ? 1 : 1 + random.nextInt(3);
        final at = d.add(Duration(hours: 10 + random.nextInt(8), minutes: random.nextInt(60)));
        sale(p, qty, at, random.nextDouble() < 0.3 ? 'eSewa' : 'Cash');
      }
    }
    if (d.day == 1) spend('Shop rent', 'Rent', 800000, d.add(const Duration(hours: 9)));
    if (d.day == 15) spend('Electricity bill', 'Utilities', 80000 + random.nextInt(5) * 5000, d.add(const Duration(hours: 9)));
    if (d.day == 10 || d.day == 25) {
      spend('Packaging materials', 'Supplies', 100000 + random.nextInt(6) * 10000, d.add(const Duration(hours: 9, minutes: 30)));
    }
    if (d.weekday == DateTime.sunday && random.nextDouble() < 0.5) {
      final p = [tote, purse, garland, journal][random.nextInt(4)];
      final qty = 5 + random.nextInt(6);
      spend('Bought ${qtyText(qty)} × ${p.name}', 'Stock purchase', qty * p.costPaisa!, d.add(const Duration(hours: 8)),
          stocked: p, qty: qty);
    }
  }

  // Today so far.
  sale(garland, 2, ago(25), 'eSewa');
  sale(purse, 2, ago(70), 'Cash');
  spend('Packaging materials', 'Supplies', 125000, ago(150));

  // Invoices and receipts.
  _Invoice invoice(_Party who, List<(_Product, num)> items, DateTime at, {num? percentOff}) {
    final inv = _Invoice(id('i'), sale: true, party: who, createdAt: at, lines: [
      for (final (p, q) in items)
        _Line(id('l'), productId: p.id, description: p.name, quantity: q, unit: p.unit, ratePaisa: p.pricePaisa)
          ..unitCostPaisa = p.costPaisa,
    ]);
    s._sums(inv, percentOff == null ? null : {'type': 'percent', 'value': '$percentOff'});
    inv
      ..number = 'INV-${(++s._invoiceSeq).toString().padLeft(4, '0')}'
      ..status = 'unpaid'
      ..issuedAt = at
      ..dueOn = DateTime(at.year, at.month, at.day + 7)
      ..payToken = 'demo-${inv.id}'
      ..costPaisa = items.fold<int>(0, (a, e) => a + (e.$2 * e.$1.costPaisa!).round());
    s._invoices.add(inv);
    return inv;
  }

  void paid(_Invoice inv, int amount, String method, DateTime at) {
    final full = inv.paidPaisa + amount >= inv.totalPaisa - inv.returnedPaisa;
    final which = full && inv.paidPaisa == 0 ? '' : (full ? ' · final payment' : ' · part payment');
    inv
      ..paidPaisa += amount
      ..paymentMethod = method;
    if (full) {
      inv
        ..status = 'paid'
        ..paidAt = at;
    }
    s._txns.add(_Txn(
      id('t'),
      inv.sale ? 'sale' : 'expense',
      '${inv.sale ? 'Invoice' : 'Bill'} ${inv.number} · ${inv.party.name}$which',
      inv.sale ? 'Sale' : 'Stock purchase',
      amount,
      at,
      paymentMethod: method == 'esewa' ? 'eSewa' : 'Cash',
      invoiceId: inv.id,
      source: inv.sale ? 'invoice' : 'bill',
      costPaisa: inv.sale ? DemoServer._costShare(amount, inv.costPaisa, inv.totalPaisa) : null,
      stockPaisa: inv.sale ? 0 : amount,
    ));
  }

  invoice(hari, [(shawl, 1), (purse, 2)], day(12, 11, 20)); // overdue
  paid(invoice(cash, [(tote, 2)], day(3, 14, 5)), 160000, 'cash', day(3, 14, 5));
  final mayaInv = invoice(maya, [(sleeve, 1), (journal, 1)], day(4, 16, 40), percentOff: 10);
  paid(mayaInv, 100000, 'cash', day(4, 16, 42));
  final sitaInv = invoice(sita, [(bowl, 1)], day(1, 15, 10));
  paid(sitaInv, sitaInv.totalPaisa, 'esewa', ago(40));

  // Dealers' bills.
  _Invoice bill(_Party dealer, String number, List<(String, _Product?, num, int)> items, DateTime at) {
    final b = _Invoice(id('i'), sale: false, party: dealer, createdAt: at, lines: [
      for (final (name, p, q, rate) in items)
        _Line(id('l'), productId: p?.id, description: name, quantity: q, unit: p?.unit ?? 'pcs', ratePaisa: rate),
    ])
      ..number = number;
    s._sums(b, null);
    s._invoices.add(b);
    return b;
  }

  void accepted(_Invoice b, DateTime at) {
    for (final l in b.lines) {
      l
        ..acceptAction = 'add_to_product'
        ..stockQuantity = l.quantity;
    }
    b
      ..status = 'accepted'
      ..decidedAt = at;
  }

  final oldPaper = bill(paper, 'LPU-0006', [('Lokta paper journal', journal, 15, 38000)], day(60, 10));
  accepted(oldPaper, day(60, 12));
  paid(oldPaper, oldPaper.totalPaisa, 'esewa', day(59, 9));

  final oldFelt = bill(felt, 'HC-0011', [('Felt ball garland', garland, 20, 18000), ('Felt laptop sleeve', sleeve, 5, 110000)], day(40, 11));
  accepted(oldFelt, day(40, 13));
  paid(oldFelt, oldFelt.totalPaisa, 'cash', day(38, 10));

  final owedFelt = bill(felt, 'HC-0012', [('Felt laptop sleeve', sleeve, 10, 110000)], day(6, 10));
  accepted(owedFelt, day(6, 12));
  paid(owedFelt, 500000, 'cash', day(6, 12, 5));

  // A bill answering the shop's order, waiting to be accepted. Greeting cards are new to the shop.
  final waiting = bill(paper, 'LPU-0007', [('Lokta paper journal', null, 20, 38000), ('Lokta greeting cards', null, 50, 6000)], ago(90))
    ..status = 'pending'
    ..note = 'For your order of 20 Lokta paper journals. The cards are new: try 50.';
  s._orders.add(_Order('o-s1', paper, journal.id, journal.name, 20, 'pcs', null, day(2, 17))
    ..status = 'billed'
    ..billId = waiting.id);

  // What the owner was told.
  s._notify('low_stock', productId: journal.id, at: day(1, 17, 30),
      args: {'product': journal.name, 'stock': '2', 'unit': 'pcs'}).read = true;
  s._notify('credit_overdue', at: day(0, 9),
      args: {'count': '1', 'amount': Fmt.paisa(560000)}).read = true;
  s._notify('bill_received', invoiceId: waiting.id, at: ago(90),
      args: {'dealer': paper.name, 'amount': Fmt.paisa(waiting.totalPaisa)});
  s._notify('invoice_paid', invoiceId: sitaInv.id, at: ago(40),
      args: {'customer': sita.name, 'amount': Fmt.paisa(sitaInv.totalPaisa), 'number': sitaInv.number!});
}
