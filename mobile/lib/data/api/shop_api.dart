import '../../l10n/l10n.dart';
import 'invoice_api.dart' show dayString;
import 'api_client.dart';

/// A dealer the shop can order from.
class Dealer {
  const Dealer({
    required this.id,
    required this.name,
    this.phone,
    this.location,
    required this.inPortal,
    required this.productIds,
    this.owedPaisa = 0,
    this.openBills = 0,
  });

  factory Dealer.fromJson(Map<String, dynamic> j) => Dealer(
    id: j['id'] as String,
    name: j['name'] as String,
    phone: j['phone'] as String?,
    location: j['location'] as String?,
    inPortal: j['inPortal'] as bool,
    productIds: [for (final id in j['productIds'] as List) id as String],
    owedPaisa: j['owedPaisa'] as int? ?? 0,
    openBills: j['openBills'] as int? ?? 0,
  );

  final String id;
  final String name;
  final String? phone;
  final String? location;

  /// A demo dealer: the order shows up in the dealer portal.
  final bool inPortal;

  /// Products this dealer has billed the shop for before.
  final List<String> productIds;

  /// What the shop still owes this dealer on accepted bills.
  final int owedPaisa;
  final int openBills;
}

/// An order sent to a dealer.
class DealerOrder {
  const DealerOrder({
    required this.id,
    required this.dealerName,
    this.dealerPhone,
    this.productId,
    required this.description,
    required this.quantity,
    required this.unit,
    required this.status,
    required this.inPortal,
    required this.messageText,
    required this.createdAt,
  });

  factory DealerOrder.fromJson(Map<String, dynamic> j) => DealerOrder(
    id: j['id'] as String,
    dealerName: j['dealerName'] as String,
    dealerPhone: j['dealerPhone'] as String?,
    productId: j['productId'] as String?,
    description: j['description'] as String,
    quantity: j['quantity'] as String,
    unit: j['unit'] as String,
    status: j['status'] as String,
    inPortal: j['inPortal'] as bool,
    messageText: j['messageText'] as String,
    createdAt: DateTime.parse(j['createdAt'] as String).toLocal(),
  );

  final String id;
  final String dealerName;
  final String? dealerPhone;
  final String? productId;
  final String description;
  final String quantity;
  final String unit;

  /// sent, billed or cancelled.
  final String status;
  final bool inPortal;

  /// The order as a message, to share with a dealer who is not in the portal.
  final String messageText;
  final DateTime createdAt;
}

/// One row of a CSV import preview.
class ImportRow {
  const ImportRow({required this.line, required this.summary, required this.action, this.problem});

  factory ImportRow.fromJson(Map<String, dynamic> j) => ImportRow(
    line: j['line'] as int,
    summary: j['summary'] as String,
    action: j['action'] as String,
    problem: j['problem'] as String?,
  );

  final int line;
  final String summary;

  /// create, update or skip.
  final String action;
  final String? problem;
}

class ImportResult {
  const ImportResult({required this.rows, required this.ready, required this.skipped, required this.committed});

  factory ImportResult.fromJson(Map<String, dynamic> j) => ImportResult(
    rows: [for (final r in j['rows'] as List) ImportRow.fromJson((r as Map).cast())],
    ready: j['ready'] as int,
    skipped: j['skipped'] as int,
    committed: j['committed'] as bool,
  );

  final List<ImportRow> rows;
  final int ready;
  final int skipped;
  final bool committed;
}

/// What CSV import and export work on.
enum DataKind {
  products('products', 'Inventory'),
  records('records', 'Sales and purchases');

  const DataKind(this.path, this.label);

  final String path;
  final String label;
}

/// A customer and what they still owe.
class CustomerBalance {
  const CustomerBalance({
    required this.id,
    required this.name,
    this.phone,
    required this.owedPaisa,
    required this.invoiceCount,
    this.overduePaisa = 0,
  });

  factory CustomerBalance.fromJson(Map<String, dynamic> j) => CustomerBalance(
    id: j['id'] as String,
    name: j['name'] as String,
    phone: j['phone'] as String?,
    owedPaisa: j['unpaidPaisa'] as int? ?? 0,
    invoiceCount: j['invoiceCount'] as int? ?? 0,
    overduePaisa: j['overduePaisa'] as int? ?? 0,
  );

  final String id;
  final String name;
  final String? phone;
  final int owedPaisa;
  final int invoiceCount;

  /// The part of [owedPaisa] past its due date.
  final int overduePaisa;
}

/// One bill on a customer's statement.
class StatementBill {
  const StatementBill({
    required this.id,
    required this.number,
    required this.status,
    required this.totalPaisa,
    required this.paidPaisa,
    required this.amountDuePaisa,
    this.issuedAt,
    this.dueOn,
    this.overdueDays = 0,
  });

  factory StatementBill.fromJson(Map<String, dynamic> j) => StatementBill(
    id: j['id'] as String,
    number: j['number'] as String,
    status: j['status'] as String,
    totalPaisa: (j['totalPaisa'] as int) - (j['returnedPaisa'] as int? ?? 0),
    paidPaisa: j['paidPaisa'] as int? ?? 0,
    amountDuePaisa: j['amountDuePaisa'] as int? ?? 0,
    issuedAt: j['issuedAt'] == null ? null : DateTime.parse(j['issuedAt'] as String).toLocal(),
    dueOn: j['dueOn'] == null ? null : DateTime.parse(j['dueOn'] as String),
    overdueDays: j['overdueDays'] as int? ?? 0,
  );

  final String id;
  final String number;
  final String status;

  /// After returns.
  final int totalPaisa;
  final int paidPaisa;
  final int amountDuePaisa;
  final DateTime? issuedAt;
  final DateTime? dueOn;
  final int overdueDays;
}

class StatementPayment {
  const StatementPayment({required this.at, required this.amountPaisa, this.method, this.invoiceNumber});

  factory StatementPayment.fromJson(Map<String, dynamic> j) => StatementPayment(
    at: DateTime.parse(j['occurredAt'] as String).toLocal(),
    amountPaisa: j['amountPaisa'] as int,
    method: j['method'] as String?,
    invoiceNumber: j['invoiceNumber'] as String?,
  );

  final DateTime at;

  /// Minus for money given back on a return.
  final int amountPaisa;
  final String? method;
  final String? invoiceNumber;
}

/// Everything a customer was billed, what they paid and what they owe.
class Statement {
  const Statement({
    required this.customer,
    required this.balancePaisa,
    required this.bills,
    required this.payments,
    this.overduePaisa = 0,
  });

  factory Statement.fromJson(Map<String, dynamic> j) => Statement(
    customer: CustomerBalance.fromJson((j['customer'] as Map).cast()),
    balancePaisa: j['balancePaisa'] as int,
    overduePaisa: j['overduePaisa'] as int? ?? 0,
    bills: [for (final b in j['bills'] as List) StatementBill.fromJson((b as Map).cast())],
    payments: [for (final p in j['payments'] as List) StatementPayment.fromJson((p as Map).cast())],
  );

  final CustomerBalance customer;
  final int balancePaisa;
  final int overduePaisa;
  final List<StatementBill> bills;
  final List<StatementPayment> payments;
}

/// What one product sold, earned and cost over a period.
class ProductProfit {
  const ProductProfit({
    required this.productId,
    required this.name,
    required this.unit,
    required this.quantitySold,
    required this.revenuePaisa,
    this.profitPaisa,
    this.marginPct,
  });

  factory ProductProfit.fromJson(Map<String, dynamic> j) => ProductProfit(
    productId: j['productId'] as String,
    name: j['name'] as String,
    unit: j['unit'] as String,
    quantitySold: j['quantitySold'] as String,
    revenuePaisa: j['revenuePaisa'] as int,
    profitPaisa: j['profitPaisa'] as int?,
    marginPct: (j['marginPct'] as num?)?.toDouble(),
  );

  final String productId;
  final String name;
  final String unit;
  final String quantitySold;
  final int revenuePaisa;

  /// Null when some of it was sold without a cost price.
  final int? profitPaisa;
  final double? marginPct;
}

/// Orders to dealers, customer credit, profit per product, and CSV import and export.
class ShopApi {
  ShopApi(this.api);

  final ApiClient api;

  Future<List<Dealer>> dealers() async =>
      [for (final d in await api.get('/dealers') as List) Dealer.fromJson((d as Map).cast())];

  Future<DealerOrder> order({
    required String dealerId,
    required String productId,
    required String quantity,
    String? note,
  }) async => DealerOrder.fromJson(
    (await api.post('/orders', {
      'dealerId': dealerId,
      'productId': productId,
      'quantity': quantity,
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
    }) as Map).cast(),
  );

  Future<List<DealerOrder>> orders({String? status}) async => [
    for (final o in await api.get('/orders', query: {'status': ?status}) as List)
      DealerOrder.fromJson((o as Map).cast()),
  ];

  Future<DealerOrder> cancelOrder(String id) async =>
      DealerOrder.fromJson((await api.post('/orders/$id/cancel') as Map).cast());

  /// Customers who owe the shop, most owed first.
  Future<List<CustomerBalance>> owing() async => [
    for (final c in await api.get('/customers', query: {'owing': 'true', 'limit': '200'}) as List)
      CustomerBalance.fromJson((c as Map).cast()),
  ];

  Future<Statement> statement(String customerId) async =>
      Statement.fromJson((await api.get('/customers/$customerId/statement') as Map).cast());

  /// Cash (or eSewa sent straight to the shop) toward what the customer owes; pays their
  /// oldest bills first.
  Future<Statement> payToward(String customerId, int amountPaisa, {bool esewa = false}) async => Statement.fromJson(
    (await api.post('/customers/$customerId/payments', {'amountPaisa': amountPaisa, 'method': esewa ? 'esewa' : 'cash'})
            as Map)
        .cast(),
  );

  /// A polite reminder listing what is owed, with pay links, to share.
  Future<String> reminder(String customerId) async =>
      ((await api.post('/customers/$customerId/reminder')) as Map)['text'] as String;

  /// Profit per product this month so far (in the owner's calendar), most profit first.
  Future<List<ProductProfit>> productProfit() async {
    final now = DateTime.now();
    final from = BizCalendar.monthStart(now);
    final data = await api.get('/reports/products', query: {'from': dayString(from), 'to': dayString(now)}) as Map;
    return [for (final p in data['products'] as List) ProductProfit.fromJson((p as Map).cast())];
  }

  /// The CSV text and a file name for it.
  Future<({String filename, String csv, int rows})> export(DataKind kind) async {
    final data = await api.get('/data/export/${kind.path}') as Map;
    return (filename: data['filename'] as String, csv: data['csv'] as String, rows: data['rows'] as int);
  }

  /// Checks a CSV file ([commit] false) or saves its good rows ([commit] true).
  Future<ImportResult> import(DataKind kind, String csv, {required bool commit}) async =>
      ImportResult.fromJson(
        (await api.post('/data/import/${kind.path}', {'csv': csv, 'commit': commit}) as Map).cast(),
      );
}
