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
  });

  final TransactionType type;
  final String description;
  final String category;
  final int amount;
  final int? quantity;
  final String? unit;
  final int? unitPrice;
  final String? paymentMethod;

  /// Inventory product this line refers to, when it is a product sale.
  final String? productId;
}
