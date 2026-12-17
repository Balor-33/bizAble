import 'business_transaction.dart';

class TransactionDraft {
  const TransactionDraft({
    required this.type,
    required this.description,
    required this.category,
    required this.amount,
    this.quantity,
    this.unit,
    this.unitPrice,
    this.paymentMethod,
    this.productId,
    this.allowNegativeStock = false,
  });

  final TransactionType type;
  final String description;
  final String category;
  final int amount;
  final num? quantity;
  final String? unit;
  final int? unitPrice;
  final String? paymentMethod;

  /// Inventory product this line refers to, when it is a product sale.
  final String? productId;

  /// The owner chose "Record anyway" for a sale of more than the stock count:
  /// the sale really happened, so stock goes below zero until it is counted again.
  final bool allowNegativeStock;
}
