/// An invoice (a sale to a customer) or a bill (a purchase from a dealer).
/// Money is in paisa, quantities are the backend's decimal strings.
class Invoice {
  const Invoice({
    required this.id,
    required this.number,
    required this.status,
    required this.party,
    required this.lines,
    required this.subtotalPaisa,
    required this.discountPaisa,
    required this.totalPaisa,
    required this.createdAt,
    this.discount,
    this.note,
    this.issuedAt,
    this.paidAt,
    this.rejectReason,
    this.paymentMethod,
    this.payUrl,
  });

  factory Invoice.fromJson(Map<String, dynamic> j) => Invoice(
    id: j['id'] as String,
    number: j['number'] as String?,
    status: j['status'] as String,
    party: Party.fromJson(((j['customer'] ?? j['dealer']) as Map?)?.cast<String, dynamic>()),
    lines: [
      for (final l in (j['lines'] as List)) InvoiceLine.fromJson((l as Map).cast<String, dynamic>()),
    ],
    subtotalPaisa: j['subtotalPaisa'] as int,
    discountPaisa: j['discountPaisa'] as int,
    totalPaisa: j['totalPaisa'] as int,
    discount: j['discount'] == null ? null : Discount.fromJson((j['discount'] as Map).cast<String, dynamic>()),
    note: j['note'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String),
    issuedAt: _date(j['issuedAt']),
    paidAt: _date(j['paidAt']),
    rejectReason: j['rejectReason'] as String?,
    paymentMethod: j['paymentMethod'] as String?,
    payUrl: j['payUrl'] as String?,
  );

  final String id;

  /// INV-0001 for invoices, the dealer's number for bills. Null for a draft.
  final String? number;

  /// Invoices: draft, unpaid, paid, cancelled.
  /// Bills: pending, accepted, rejected, paid, withdrawn.
  final String status;

  /// The customer of an invoice, the dealer of a bill.
  final Party party;
  final List<InvoiceLine> lines;
  final int subtotalPaisa;
  final int discountPaisa;
  final int totalPaisa;
  final Discount? discount;
  final String? note;
  final DateTime createdAt;
  final DateTime? issuedAt;
  final DateTime? paidAt;
  final String? rejectReason;
  final String? paymentMethod;

  /// The public pay page the QR code holds.
  final String? payUrl;

  String get title => number ?? 'Draft';
  DateTime get date => issuedAt ?? createdAt;
}

class Party {
  const Party({required this.id, required this.name, this.phone});

  factory Party.fromJson(Map<String, dynamic>? j) => j == null
      ? const Party(id: '', name: 'Unknown')
      : Party(id: j['id'] as String, name: j['name'] as String, phone: j['phone'] as String?);

  final String id;
  final String name;
  final String? phone;
}

class Discount {
  const Discount({required this.type, this.value, this.valuePaisa});

  factory Discount.fromJson(Map<String, dynamic> j) =>
      Discount(type: j['type'] as String, value: j['value'] as String?, valuePaisa: j['valuePaisa'] as int?);

  /// "percent" or "amount".
  final String type;
  final String? value;
  final int? valuePaisa;
}

class InvoiceLine {
  const InvoiceLine({
    required this.id,
    required this.description,
    required this.quantity,
    required this.unit,
    required this.ratePaisa,
    required this.lineTotalPaisa,
    this.productId,
    this.match,
    this.acceptAction,
    this.stockQuantity,
  });

  factory InvoiceLine.fromJson(Map<String, dynamic> j) => InvoiceLine(
    id: j['id'] as String,
    productId: j['productId'] as String?,
    description: j['description'] as String,
    quantity: j['quantity'] as String,
    unit: j['unit'] as String,
    ratePaisa: j['ratePaisa'] as int,
    lineTotalPaisa: j['lineTotalPaisa'] as int,
    match: j['match'] == null ? null : LineMatch.fromJson((j['match'] as Map).cast<String, dynamic>()),
    acceptAction: j['acceptAction'] as String?,
    stockQuantity: j['stockQuantity'] as String?,
  );

  final String id;
  final String? productId;
  final String description;
  final String quantity;
  final String unit;
  final int ratePaisa;
  final int lineTotalPaisa;

  /// Bills: the product this line probably adds to.
  final LineMatch? match;
  final String? acceptAction;
  final String? stockQuantity;
}

class LineMatch {
  const LineMatch({required this.productId, required this.productName, required this.reason});

  factory LineMatch.fromJson(Map<String, dynamic> j) => LineMatch(
    productId: j['productId'] as String,
    productName: j['productName'] as String,
    reason: j['reason'] as String,
  );

  final String productId;
  final String productName;

  /// same_name, similar_name or previous_bill.
  final String reason;
}

/// What a bill line does on accept.
enum AcceptAction { addToProduct, createProduct, noStock }

class AcceptLine {
  const AcceptLine({required this.lineId, required this.action, this.productId, this.stockQuantity});

  final String lineId;
  final AcceptAction action;
  final String? productId;

  /// Needed when the bill's unit differs from the product's (a packet into kg).
  final String? stockQuantity;

  Map<String, dynamic> toJson() => {
    'lineId': lineId,
    'action': switch (action) {
      AcceptAction.addToProduct => 'add_to_product',
      AcceptAction.createProduct => 'create_product',
      AcceptAction.noStock => 'no_stock',
    },
    if (productId != null) 'productId': productId,
    if (stockQuantity != null) 'stockQuantity': stockQuantity,
  };
}

/// A line of the invoice form.
class InvoiceLineDraft {
  InvoiceLineDraft({this.productId, this.description = '', this.quantity = '1', this.unit = 'pcs', this.ratePaisa});

  String? productId;
  String description;
  String quantity;
  String unit;
  int? ratePaisa;

  int get totalPaisa {
    final q = double.tryParse(quantity) ?? 0;
    return ((ratePaisa ?? 0) * q).round();
  }

  Map<String, dynamic> toJson() => {
    if (productId != null) 'productId': productId,
    if (description.trim().isNotEmpty) 'description': description.trim(),
    'quantity': quantity,
    'unit': unit,
    if (ratePaisa != null) 'ratePaisa': ratePaisa,
  };
}

/// Opening eSewa: in the browser (ePay) or the eSewa app (Intent).
class Checkout {
  const Checkout({required this.paymentId, required this.url, required this.flow});

  factory Checkout.fromJson(Map<String, dynamic> j) => Checkout(
    paymentId: j['paymentId'] as String,
    url: j['checkoutUrl'] as String,
    flow: (j['flow'] as String?) ?? 'epay',
  );

  final String paymentId;
  final String url;
  final String flow;
}

class AppNotification {
  const AppNotification({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    required this.read,
    required this.createdAt,
    this.invoiceId,
    this.productId,
  });

  factory AppNotification.fromJson(Map<String, dynamic> j) => AppNotification(
    id: j['id'] as String,
    type: j['type'] as String,
    title: j['title'] as String,
    body: j['body'] as String,
    read: j['read'] as bool,
    createdAt: DateTime.parse(j['createdAt'] as String),
    invoiceId: j['invoiceId'] as String?,
    productId: j['productId'] as String?,
  );

  final String id;

  /// invoice_paid, bill_received, bill_paid, low_stock, …
  final String type;
  final String title;
  final String body;
  final bool read;
  final DateTime createdAt;
  final String? invoiceId;
  final String? productId;
}

/// Home's "To collect" and "To pay".
class Outstanding {
  const Outstanding({
    this.toCollectPaisa = 0,
    this.invoiceCount = 0,
    this.toPayPaisa = 0,
    this.billCount = 0,
  });

  final int toCollectPaisa;
  final int invoiceCount;
  final int toPayPaisa;
  final int billCount;
}

DateTime? _date(Object? value) => value == null ? null : DateTime.parse(value as String);
