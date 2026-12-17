import '../l10n/l10n.dart';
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
    this.returnedPaisa = 0,
    this.paidPaisa = 0,
    int? amountDuePaisa,
    this.returns = const [],
    this.dueOn,
    this.overdueDays = 0,
  }) : amountDuePaisa = amountDuePaisa ?? totalPaisa - returnedPaisa - paidPaisa;

  factory Invoice.fromJson(Map<String, dynamic> j) => Invoice(
    id: j['id'] as String,
    number: j['number'] as String?,
    status: j['status'] as String,
    party: Party.fromJson(
      ((j['customer'] ?? j['dealer']) as Map?)?.cast<String, dynamic>(),
    ),
    lines: [
      for (final l in (j['lines'] as List))
        InvoiceLine.fromJson((l as Map).cast<String, dynamic>()),
    ],
    subtotalPaisa: j['subtotalPaisa'] as int,
    discountPaisa: j['discountPaisa'] as int,
    totalPaisa: j['totalPaisa'] as int,
    discount: j['discount'] == null
        ? null
        : Discount.fromJson((j['discount'] as Map).cast<String, dynamic>()),
    note: j['note'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String),
    issuedAt: _date(j['issuedAt']),
    paidAt: _date(j['paidAt']),
    rejectReason: j['rejectReason'] as String?,
    paymentMethod: j['paymentMethod'] as String?,
    payUrl: j['payUrl'] as String?,
    returnedPaisa: j['returnedPaisa'] as int? ?? 0,
    paidPaisa: j['paidPaisa'] as int? ?? 0,
    amountDuePaisa: j['amountDuePaisa'] as int?,
    dueOn: j['dueOn'] == null ? null : DateTime.parse(j['dueOn'] as String),
    overdueDays: j['overdueDays'] as int? ?? 0,
    returns: [
      for (final r in (j['returns'] as List?) ?? const [])
        ReturnRecord.fromJson((r as Map).cast<String, dynamic>()),
    ],
  );

  final String id;

  /// INV-0001 for invoices, the dealer's number for bills. Null for a draft.
  final String? number;

  /// Invoices: draft, unpaid, paid, cancelled, returned.
  /// Bills: pending, accepted, rejected, paid, withdrawn, returned.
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

  /// The value of everything returned so far, after its share of the discount.
  final int returnedPaisa;

  /// Paid so far, in one payment or several.
  final int paidPaisa;

  /// What is still to be paid: the total less returns less what was paid.
  final int amountDuePaisa;

  /// The day a sale invoice should be paid by.
  final DateTime? dueOn;

  /// Days past [dueOn] while something is still owed; 0 when not overdue.
  final int overdueDays;
  bool get isOverdue => overdueDays > 0;

  /// Some of it is paid, the rest is still owed.
  bool get isPartPaid => paidPaisa > 0 && const {'unpaid', 'accepted'}.contains(status);
  final List<ReturnRecord> returns;

  /// Something on it can still be returned: an issued invoice or an accepted bill, paid or not.
  bool get canReturn =>
      const {'unpaid', 'paid', 'accepted'}.contains(status) &&
      lines.any((l) => l.returnableQty > 0);

  String get title => number ?? tr('Draft');
  DateTime get date => issuedAt ?? createdAt;
}

class Party {
  const Party({required this.id, required this.name, this.phone});

  factory Party.fromJson(Map<String, dynamic>? j) => j == null
      ? const Party(id: '', name: 'Unknown')
      : Party(
          id: j['id'] as String,
          name: j['name'] as String,
          phone: j['phone'] as String?,
        );

  final String id;
  final String name;
  final String? phone;
}

class Discount {
  const Discount({required this.type, this.value, this.valuePaisa});

  factory Discount.fromJson(Map<String, dynamic> j) => Discount(
    type: j['type'] as String,
    value: j['value'] as String?,
    valuePaisa: j['valuePaisa'] as int?,
  );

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
    this.returnedQuantity = '0',
  });

  factory InvoiceLine.fromJson(Map<String, dynamic> j) => InvoiceLine(
    id: j['id'] as String,
    productId: j['productId'] as String?,
    description: j['description'] as String,
    quantity: j['quantity'] as String,
    unit: j['unit'] as String,
    ratePaisa: j['ratePaisa'] as int,
    lineTotalPaisa: j['lineTotalPaisa'] as int,
    match: j['match'] == null
        ? null
        : LineMatch.fromJson((j['match'] as Map).cast<String, dynamic>()),
    acceptAction: j['acceptAction'] as String?,
    stockQuantity: j['stockQuantity'] as String?,
    returnedQuantity: j['returnedQuantity'] as String? ?? '0',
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

  /// How much of this line has come back (customer) or gone back (dealer).
  final String returnedQuantity;

  /// How much can still be returned, rounded to the backend's 3 decimal places.
  num get returnableQty {
    final left =
        (num.tryParse(quantity) ?? 0) - (num.tryParse(returnedQuantity) ?? 0);
    return (left * 1000).round() / 1000;
  }
}

/// One return: goods back from a customer, or back to a dealer.
class ReturnRecord {
  const ReturnRecord({
    required this.id,
    required this.amountPaisa,
    required this.refundMethod,
    required this.lines,
    required this.createdAt,
    this.reason,
  });

  factory ReturnRecord.fromJson(Map<String, dynamic> j) => ReturnRecord(
    id: j['id'] as String,
    amountPaisa: j['amountPaisa'] as int,
    refundMethod: j['refundMethod'] as String,
    reason: j['reason'] as String?,
    createdAt: DateTime.parse(j['createdAt'] as String),
    lines: [
      for (final l in (j['lines'] as List))
        (
          description: (l as Map)['description'] as String,
          quantity: l['quantity'] as String,
          unit: l['unit'] as String,
        ),
    ],
  );

  final String id;
  final int amountPaisa;

  /// cash or esewa: money went back. none: it came off what was still owed.
  final String refundMethod;
  final String? reason;
  final DateTime createdAt;
  final List<({String description, String quantity, String unit})> lines;
}

class LineMatch {
  const LineMatch({
    required this.productId,
    required this.productName,
    required this.reason,
  });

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
  const AcceptLine({
    required this.lineId,
    required this.action,
    this.productId,
    this.stockQuantity,
  });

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
  InvoiceLineDraft({
    this.productId,
    this.description = '',
    this.quantity = '1',
    this.unit = 'pcs',
    this.ratePaisa,
  });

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
  const Checkout({
    required this.paymentId,
    required this.url,
    required this.flow,
  });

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
    this.overduePaisa = 0,
    this.overdueCustomers = 0,
  });

  final int toCollectPaisa;
  final int invoiceCount;

  /// The part of [toCollectPaisa] past its due date, and how many customers owe it.
  final int overduePaisa;
  final int overdueCustomers;
  final int toPayPaisa;
  final int billCount;
}

DateTime? _date(Object? value) =>
    value == null ? null : DateTime.parse(value as String);
