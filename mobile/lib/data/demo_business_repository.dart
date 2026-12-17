import 'dart:math';

import '../domain/business_profile.dart';
import '../domain/business_transaction.dart';
import '../domain/invoice.dart';
import '../domain/product.dart';
import '../domain/transaction_draft.dart';
import 'business_repository.dart';

/// Sample business from the design: Sarita Handicrafts in Pokhara.
///
/// Today's entries match the design's mockups; six months of history are
/// generated from a fixed seed so charts and insights look the same on
/// every launch.
class DemoBusinessRepository implements BusinessRepository {
  DemoBusinessRepository({DateTime? now}) : _products = [..._seedProducts] {
    _transactions = _seedTransactions(now ?? DateTime.now());
  }

  static const _business = BusinessProfile(
    name: 'Sarita Handicrafts',
    ownerName: 'Sarita Adhikari',
    location: 'Pokhara, Nepal',
  );

  static const _seedProducts = [
    Product(
      id: 'dhaka-tote',
      name: 'Dhaka tote bag',
      price: 800,
      stock: 3,
      visual: ProductVisual.bag,
    ),
    Product(
      id: 'felt-sleeve',
      name: 'Felt laptop sleeve',
      price: 1800,
      stock: 18,
      visual: ProductVisual.sleeve,
    ),
    Product(
      id: 'coin-purse',
      name: 'Woven coin purse',
      price: 550,
      stock: 9,
      visual: ProductVisual.purse,
    ),
    Product(
      id: 'lokta-journal',
      name: 'Lokta paper journal',
      price: 650,
      stock: 2,
      visual: ProductVisual.journal,
    ),
  ];

  final List<Product> _products;
  late final List<BusinessTransaction> _transactions;

  @override
  BusinessProfile get business => _business;

  @override
  List<BusinessTransaction> get transactions =>
      List<BusinessTransaction>.unmodifiable(_transactions);

  @override
  List<Product> get products => List<Product>.unmodifiable(_products);

  @override
  Outstanding get outstanding => const Outstanding();

  @override
  Future<void> refresh() async {}

  @override
  Future<BusinessTransaction> recordDraft(TransactionDraft draft, DateTime now) async {
    final transaction = BusinessTransaction(
      id: 'local-${now.microsecondsSinceEpoch}',
      type: draft.type,
      description: draft.description,
      amount: draft.amount,
      category: draft.category,
      occurredAt: now,
      quantity: draft.quantity,
      unit: draft.unit,
      unitPrice: draft.unitPrice,
      paymentMethod: draft.paymentMethod,
      productId: draft.productId,
      cost: draft.type == TransactionType.sale ? _demoCost(draft.productId, draft.quantity, draft.amount) : null,
      stockPart: draft.type == TransactionType.expense && draft.productId != null ? draft.amount : 0,
    );
    _transactions.insert(0, transaction);
    _transactions.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    _moveStock(draft.productId, draft.type, draft.quantity ?? 0, undo: false);
    return transaction;
  }

  void _moveStock(String? productId, TransactionType type, num quantity, {required bool undo}) {
    final index = _products.indexWhere((p) => p.id == productId);
    if (index == -1) return;
    final product = _products[index];
    final sign = (type == TransactionType.sale) != undo ? -1 : 1;
    final after = product.stock + sign * quantity;
    _products[index] = product.copyWith(stock: after < 0 ? 0 : roundQty(after));
  }

  @override
  Future<void> deleteTransaction(BusinessTransaction transaction) async {
    _transactions.removeWhere((t) => t.id == transaction.id);
    _moveStock(transaction.productId, transaction.type, transaction.quantity ?? 0, undo: true);
  }

  @override
  Future<Product> saveProduct(Product product, {required bool isNew}) async {
    final index = _products.indexWhere((p) => p.id == product.id);
    if (index == -1) {
      _products.add(product);
    } else {
      _products[index] = product;
    }
    return product;
  }

  static List<BusinessTransaction> _seedTransactions(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    DateTime at(int hour, int minute) =>
        today.add(Duration(hours: hour, minutes: minute));

    BusinessTransaction sale(
      String id,
      Product p,
      int quantity,
      DateTime when,
    ) => BusinessTransaction(
      id: id,
      type: TransactionType.sale,
      description: '$quantity × ${p.name}',
      amount: quantity * p.price,
      category: 'Sale',
      occurredAt: when,
      quantity: quantity,
      unit: 'item',
      unitPrice: p.price,
      paymentMethod: 'Cash',
      productId: p.id,
      cost: (quantity * (p.costPrice ?? p.price * _demoCostShare)).round(),
    );

    final tote = _seedProducts[0];
    final sleeve = _seedProducts[1];
    final purse = _seedProducts[2];
    final journal = _seedProducts[3];

    final list = <BusinessTransaction>[
      sale('today-tote', tote, 5, at(10, 42)),
      sale('today-sleeve', sleeve, 2, at(10, 5)),
      BusinessTransaction(
        id: 'today-packaging',
        type: TransactionType.expense,
        description: 'Packaging materials',
        amount: 1250,
        category: 'Supplies',
        occurredAt: at(9, 15),
        paymentMethod: 'Cash',
      ),
      sale('today-purse', purse, 4, at(8, 48)),
    ];

    // History: from the 1st of the month five months ago until yesterday.
    final random = Random(42);
    final weighted = [tote, tote, tote, sleeve, purse, purse, journal];
    final start = DateTime(now.year, now.month - 5);
    var day = start;
    var index = 0;
    while (day.isBefore(today)) {
      // Months later in the range sell a little more, so trends rise.
      final monthIndex = (day.year - start.year) * 12 + day.month - start.month;
      final salesToday = random.nextDouble() < 0.35 + 0.08 * monthIndex ? 2 : 1;
      for (var s = 0; s < salesToday; s++) {
        final product = weighted[random.nextInt(weighted.length)];
        list.add(
          sale(
            'h${index++}',
            product,
            1 + random.nextInt(4),
            day.add(Duration(hours: 10 + random.nextInt(7))),
          ),
        );
      }
      if (day.weekday == DateTime.sunday) {
        list.add(
          BusinessTransaction(
            id: 'h${index++}',
            type: TransactionType.expense,
            description: 'Materials restock',
            amount: 5000 + random.nextInt(25) * 100,
            category: 'Materials',
            occurredAt: day.add(const Duration(hours: 9)),
            paymentMethod: 'Cash',
          ),
        );
      }
      if (day.day == 10 || day.day == 25) {
        list.add(
          BusinessTransaction(
            id: 'h${index++}',
            type: TransactionType.expense,
            description: 'Packaging materials',
            amount: 1000 + random.nextInt(6) * 100,
            category: 'Supplies',
            occurredAt: day.add(const Duration(hours: 9, minutes: 30)),
            paymentMethod: 'Cash',
          ),
        );
      }
      day = DateTime(day.year, day.month, day.day + 1);
    }

    list.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return list;
  }

  /// The sample shop's goods cost it about 60% of what they sell for.
  static const _demoCostShare = 0.6;

  int? _demoCost(String? productId, num? quantity, int amount) {
    final product = _products.where((p) => p.id == productId).firstOrNull;
    if (product == null) return productId == null ? null : (amount * _demoCostShare).round();
    if (!product.tracksStock) return 0;
    return ((quantity ?? 0) * (product.costPrice ?? product.price * _demoCostShare)).round();
  }
}
