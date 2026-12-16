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

  /// Stock bought for a product (an expense naming a product).
  bool get isPurchase => type == TransactionType.expense && productId != null;

  /// Typed in by the owner, so it can be deleted. Records from invoices,
  /// bills and returns change with those instead.
  bool get canDelete => invoiceId == null && source != 'return';
}
