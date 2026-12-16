import '../../domain/business_profile.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../business_repository.dart';
import 'api_client.dart';

/// The backend's units; anything else ("item") is sent as no unit.
const apiUnits = {'pcs', 'dozen', 'packet', 'kg', 'g', 'l', 'ml', 'm', 'hour', 'session', 'job'};

/// [BusinessRepository] on top of the BizAble API. Call [refresh] before
/// reading; the getters return what it loaded.
class ApiBusinessRepository implements BusinessRepository {
  ApiBusinessRepository(this.api);

  final ApiClient api;

  BusinessProfile? _business;
  List<BusinessTransaction> _transactions = [];
  List<Product> _products = [];
  Outstanding _outstanding = const Outstanding();

  /// How far back history is loaded, for the charts and insights.
  static const historyDays = 200;

  bool get hasBusiness => _business != null;

  /// Forget the signed-out account's data.
  void clear() {
    _business = null;
    _transactions = [];
    _products = [];
    _outstanding = const Outstanding();
  }

  @override
  BusinessProfile get business =>
      _business ?? const BusinessProfile(name: 'My business', ownerName: 'You', location: '');

  @override
  List<BusinessTransaction> get transactions => List.unmodifiable(_transactions);

  @override
  List<Product> get products => List.unmodifiable(_products);

  @override
  Outstanding get outstanding => _outstanding;

  /// The signed-in user's business, or null when they have not made one.
  Future<BusinessProfile?> loadBusiness() async {
    try {
      _business = _businessFrom(await api.get('/business'));
    } on ApiException catch (e) {
      if (e.code != 'business_required') rethrow;
      _business = null;
    }
    return _business;
  }

  Future<BusinessProfile> createBusiness({
    required String name,
    required String ownerName,
    required String location,
    bool withSampleData = false,
  }) async {
    final data = await api.post('/business', {
      'name': name,
      'ownerName': ownerName,
      'location': location,
      'withSampleData': withSampleData,
    });
    return _business = _businessFrom(data);
  }

  Future<BusinessProfile> updateBusiness({String? name, String? ownerName, String? location}) async {
    final data = await api.patch('/business', {
      'name': ?name,
      'ownerName': ?ownerName,
      'location': ?location,
    });
    return _business = _businessFrom(data);
  }

  @override
  Future<void> refresh() async {
    if (_business == null && await loadBusiness() == null) return;
    final results = await Future.wait([
      api.get('/products'),
      _loadTransactions(),
      api.get('/reports/dashboard'),
    ]);
    _products = [for (final p in results[0] as List) productFrom((p as Map).cast())];
    _transactions = results[1] as List<BusinessTransaction>;
    final dashboard = results[2] as Map;
    final collect = dashboard['toCollect'] as Map;
    final pay = dashboard['toPay'] as Map;
    _outstanding = Outstanding(
      toCollectPaisa: collect['amountPaisa'] as int,
      invoiceCount: collect['invoiceCount'] as int,
      toPayPaisa: pay['amountPaisa'] as int,
      billCount: pay['billCount'] as int,
    );
  }

  Future<List<BusinessTransaction>> _loadTransactions() async {
    final since = DateTime.now().toUtc().subtract(const Duration(days: historyDays));
    final all = <BusinessTransaction>[];
    String? cursor;
    for (var page = 0; page < 20; page++) {
      final data = await api.get('/transactions', query: {
        'from': since.toIso8601String(),
        'limit': '200',
        'cursor': ?cursor,
      }) as Map;
      all.addAll([for (final t in data['items'] as List) _transactionFrom((t as Map).cast())]);
      cursor = data['nextCursor'] as String?;
      if (cursor == null) break;
    }
    all.sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    return all;
  }

  @override
  Future<BusinessTransaction> recordDraft(TransactionDraft draft, DateTime now) async {
    final unit = draft.unit;
    final data = await api.post('/transactions', {
      'type': draft.type.name,
      'description': draft.description,
      'category': draft.category,
      'amountPaisa': draft.amount * 100,
      'occurredAt': now.toUtc().toIso8601String(),
      if (draft.quantity != null) 'quantity': qtyText(draft.quantity!),
      if (unit != null && apiUnits.contains(unit)) 'unit': unit,
      if (draft.unitPrice != null) 'unitPricePaisa': draft.unitPrice! * 100,
      'paymentMethod': ?draft.paymentMethod,
      'productId': ?draft.productId,
    }) as Map;
    final transaction = _transactionFrom((data['transaction'] as Map).cast());
    _transactions = [transaction, ..._transactions]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final product = data['product'];
    if (product is Map) _replaceProduct(productFrom(product.cast()));
    return transaction;
  }

  @override
  Future<Product> saveProduct(Product product, {required bool isNew}) async {
    Map data;
    if (isNew) {
      data = await api.post('/products', {
        'name': product.name,
        'pricePaisa': product.price * 100,
        if (product.costPrice != null) 'costPricePaisa': product.costPrice! * 100,
        'unit': apiUnits.contains(product.unit) ? product.unit : 'pcs',
        if (product.stock > 0) 'stock': qtyText(product.stock),
        if (product.tracksStock) 'lowStockThreshold': qtyText(product.lowStockThreshold),
        'tracksStock': product.tracksStock,
      }) as Map;
    } else {
      final before = _products.firstWhere((p) => p.id == product.id);
      data = await api.patch('/products/${product.id}', {
        'name': product.name,
        'pricePaisa': product.price * 100,
        'costPricePaisa': product.costPrice == null ? null : product.costPrice! * 100,
        if (product.tracksStock) 'lowStockThreshold': qtyText(product.lowStockThreshold),
      }) as Map;
      final delta = roundQty(product.stock - before.stock)!;
      if (delta != 0 && product.tracksStock) {
        data = await api.post('/products/${product.id}/stock-adjustments', {
          'delta': qtyText(delta),
          'reason': delta > 0 ? 'restock' : 'correction',
        }) as Map;
      }
    }
    final saved = productFrom(data.cast());
    _replaceProduct(saved);
    return saved;
  }

  @override
  Future<void> deleteTransaction(BusinessTransaction transaction) async {
    await api.delete('/transactions/${transaction.id}');
    _transactions = [..._transactions]..removeWhere((t) => t.id == transaction.id);
    // Deleting a sale or purchase moves stock back.
    if (transaction.productId != null) {
      final data = await api.get('/products/${transaction.productId}');
      _replaceProduct(productFrom((data as Map).cast()));
    }
  }

  /// Reload only the products (after a dealer order, an import …).
  Future<void> refreshProducts() async {
    _products = [for (final p in await api.get('/products') as List) productFrom((p as Map).cast())];
  }

  void _replaceProduct(Product product) {
    final index = _products.indexWhere((p) => p.id == product.id);
    _products = [..._products];
    if (index == -1) {
      _products.add(product);
    } else {
      _products[index] = product;
    }
  }

  static BusinessProfile _businessFrom(dynamic j) => BusinessProfile(
    name: j['name'] as String,
    ownerName: (j['ownerName'] as String).isEmpty ? j['name'] as String : j['ownerName'] as String,
    location: j['location'] as String,
    isSample: j['isSample'] as bool,
  );

  static Product productFrom(Map<String, dynamic> j) {
    final id = j['id'] as String;
    return Product(
      id: id,
      name: j['name'] as String,
      price: (j['pricePaisa'] as int) ~/ 100,
      stock: parseQty(j['stock'] as String?) ?? 0,
      lowStockThreshold: parseQty(j['lowStockThreshold'] as String?) ?? 0,
      unit: j['unit'] as String,
      tracksStock: j['tracksStock'] as bool,
      costPrice: j['costPricePaisa'] == null ? null : ((j['costPricePaisa'] as int) / 100).round(),
      soldLast30Days: parseQty(j['soldLast30Days'] as String?) ?? 0,
      usualQuantities: [for (final q in (j['usualQuantities'] as List?) ?? const []) parseQty(q as String)!],
      suggestedOrder: parseQty(j['suggestedOrder'] as String?),
      onOrder: parseQty(j['onOrder'] as String?),
      visual: ProductVisual.values[id.codeUnits.fold<int>(0, (a, b) => a + b) % ProductVisual.values.length],
    );
  }

  static BusinessTransaction _transactionFrom(Map<String, dynamic> j) => BusinessTransaction(
    id: j['id'] as String,
    type: j['type'] == 'sale' ? TransactionType.sale : TransactionType.expense,
    description: j['description'] as String,
    amount: ((j['amountPaisa'] as int) / 100).round(),
    category: j['category'] as String,
    occurredAt: DateTime.parse(j['occurredAt'] as String).toLocal(),
    quantity: parseQty(j['quantity'] as String?),
    unit: j['unit'] as String?,
    unitPrice: j['unitPricePaisa'] == null ? null : ((j['unitPricePaisa'] as int) / 100).round(),
    paymentMethod: j['paymentMethod'] as String?,
    productId: j['productId'] as String?,
    invoiceId: j['invoiceId'] as String?,
    source: (j['source'] as String?) ?? 'manual',
  );
}

/// "3.000" → 3, "2.500" → 2.5.
num? parseQty(String? text) {
  if (text == null) return null;
  final value = num.parse(text);
  return value == value.truncate() ? value.toInt() : value;
}
