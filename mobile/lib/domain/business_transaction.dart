enum TransactionType { sale, expense }

class BusinessTransaction {
  const BusinessTransaction({
    required this.id,
    required this.type,
    required this.description,
    required this.amount,
    required this.category,
    required this.occurredAt,
    this.quantity,
    this.unit,
    this.unitPrice,
    this.paymentMethod,
    this.productId,
    this.invoiceId,
    this.source = 'manual',
    this.cost,
    this.stockPart = 0,
    this.pending,
  });

  final String id;
  final TransactionType type;
  final String description;

  /// Total amount in whole Nepali rupees for this demo transaction.
  final int amount;

  final String category;
  final DateTime occurredAt;
  final num? quantity;
  final String? unit;
  final int? unitPrice;
  final String? paymentMethod;

  /// Inventory product this line refers to, when it is a product sale.
  final String? productId;

  /// Set when this sale or expense came from a paid invoice or bill.
  final String? invoiceId;

  /// manual, assistant_text, invoice, bill, return, import …
  final String source;

  /// Sales: what the goods sold cost the shop, in rupees (null when a
  /// product had no cost price). Minus on a refund.
  final int? cost;

  /// Expenses: the part that bought stock. It is not a cost of the day; it
  /// becomes cost when the goods sell.
  final int stockPart;

  /// Saved on this phone while offline, not yet on the server.
  final PendingInfo? pending;

  bool get isPending => pending != null;

  BusinessTransaction withPending(PendingInfo? info) => BusinessTransaction(
    id: id,
    type: type,
    description: description,
    amount: amount,
    category: category,
    occurredAt: occurredAt,
    quantity: quantity,
    unit: unit,
    unitPrice: unitPrice,
    paymentMethod: paymentMethod,
    productId: productId,
    invoiceId: invoiceId,
    source: source,
    cost: cost,
    stockPart: stockPart,
    pending: info,
  );

  /// Stock bought for a product (an expense naming a product).
  bool get isPurchase => type == TransactionType.expense && productId != null;

  /// Typed in by the owner, so it can be deleted. Records from invoices,
  /// bills and returns change with those instead.
  bool get canDelete => invoiceId == null && source != 'return';
}

/// A record waiting on the phone: [problem] is set when the server refused
/// it (for example, the goods were no longer in stock).
class PendingInfo {
  const PendingInfo({required this.key, this.problem, this.problemCode});

  /// The Idempotency-Key it is sent with, so sending twice saves it once.
  final String key;
  final String? problem;
  final String? problemCode;

  bool get needsAttention => problem != null;
}
