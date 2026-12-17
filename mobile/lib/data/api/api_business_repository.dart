import '../../domain/business_profile.dart';
import '../../domain/business_transaction.dart';
import '../../domain/invoice.dart';
import '../../domain/product.dart';
import '../../domain/transaction_draft.dart';
import '../business_repository.dart';
import 'api_client.dart';
import 'auth_service.dart';
import 'local_store.dart';

/// The backend's units; anything else ("item") is sent as no unit.
const apiUnits = {'pcs', 'dozen', 'packet', 'kg', 'g', 'l', 'ml', 'm', 'hour', 'session', 'job'};

/// What [ApiBusinessRepository.syncPending] did.
class SyncResult {
  const SyncResult({this.sent = 0, this.refused = 0, this.offline = false});

  final int sent;

  /// Refused by the server; they wait on the phone for the owner to decide.
  final int refused;

  /// The connection dropped before all were sent.
  final bool offline;
}

/// [BusinessRepository] on top of the BizAble API. Call [refresh] before
/// reading; the getters return what it loaded.
///
/// Sales and purchases recorded without a connection are kept on the phone
/// ([pending]) with their Idempotency-Key and sent later, so the shop keeps
/// working without signal and nothing is saved twice.
class ApiBusinessRepository implements BusinessRepository {
  ApiBusinessRepository(this.api, [LocalStore? local]) : local = local ?? LocalStore(api.tokens.storage);

  final ApiClient api;
  final LocalStore local;

  BusinessProfile? _business;
  List<BusinessTransaction> _transactions = [];
  List<Product> _products = [];
  Outstanding _outstanding = const Outstanding();

  /// The server's answers as they came, kept on the phone for offline starts.
  Map<String, dynamic>? _rawBusiness;
  List<dynamic> _rawProducts = [];
  List<dynamic> _rawTransactions = [];
  Map<String, dynamic>? _rawDashboard;

  /// Records waiting on the phone: `{key, userId, body, problem?, problemCode?}`.
  List<Map<String, dynamic>> _queue = [];
  bool _queueLoaded = false;

  /// Who is signed in; set at sign-in. Unsent records and the saved copy
  /// belong to this account.
  SignedInUser? user;

  String? get userId => user?.id;

  /// How far back history is loaded, for the charts and insights.
  static const historyDays = 200;

  /// How long a sale waits for the server before it is kept on the phone.
  static const recordTimeout = Duration(seconds: 20);

  bool get hasBusiness => _business != null;

  /// Forget the signed-out account's data. Its unsent records stay on the
  /// phone and go out when it signs in again.
  Future<void> clear() async {
    _business = null;
    _transactions = [];
    _products = [];
    _outstanding = const Outstanding();
    _rawBusiness = null;
    _rawProducts = [];
    _rawTransactions = [];
    _rawDashboard = null;
    user = null;
    await local.clear();
  }

  // ---- records waiting on the phone ----

  List<Map<String, dynamic>> get _mine => [for (final e in _queue) if (e['userId'] == userId) e];

  /// Unsent records of the signed-in account, newest first.
  List<BusinessTransaction> get pending =>
      [for (final e in _mine.reversed) _pendingTransaction(e)];

  int get pendingCount => _mine.length;

  int get needsAttentionCount => _mine.where((e) => e['problem'] != null).length;

  Future<void> _loadQueue() async {
    if (_queueLoaded) return;
    _queue = await local.pending();
    _queueLoaded = true;
  }

  Future<void> _saveQueue() => local.savePending(_queue);

  BusinessTransaction _pendingTransaction(Map<String, dynamic> e) {
    final body = (e['body'] as Map).cast<String, dynamic>();
    final payment = (e['payment'] as Map?)?.cast<String, dynamic>();
    if (payment != null) {
      // A cash payment on an invoice, a dealer's bill or a customer's account.
      final moneyIn = payment['moneyIn'] == true;
      return BusinessTransaction(
        id: 'pending:${e['key']}',
        type: moneyIn ? TransactionType.sale : TransactionType.expense,
        description: payment['description'] as String,
        amount: ((payment['amountPaisa'] as int) / 100).round(),
        category: moneyIn ? 'Payment received' : 'Bill payment',
        occurredAt: DateTime.parse(payment['at'] as String).toLocal(),
        paymentMethod: 'Cash',
        source: 'manual',
        cost: moneyIn ? 0 : null,
        pending: PendingInfo(
          key: e['key'] as String,
          problem: e['problem'] as String?,
          problemCode: e['problemCode'] as String?,
        ),
      );
    }
    final product = body['productId'] == null
        ? null
        : _products.where((p) => p.id == body['productId']).firstOrNull;
    final quantity = parseQty(body['quantity'] as String?);
    final isSale = body['type'] == 'sale';
    return BusinessTransaction(
      id: 'pending:${e['key']}',
      type: isSale ? TransactionType.sale : TransactionType.expense,
      description: body['description'] as String,
      amount: ((body['amountPaisa'] as int) / 100).round(),
      category: body['category'] as String,
      occurredAt: DateTime.parse(body['occurredAt'] as String).toLocal(),
      quantity: quantity,
      unit: body['unit'] as String? ?? product?.unit,
      unitPrice: body['unitPricePaisa'] == null ? null : ((body['unitPricePaisa'] as int) / 100).round(),
      paymentMethod: body['paymentMethod'] as String?,
      productId: body['productId'] as String?,
      source: 'manual',
      cost: isSale ? _goodsCost(product, quantity) : null,
      stockPart: !isSale && product != null ? ((body['amountPaisa'] as int) / 100).round() : 0,
      pending: PendingInfo(
        key: e['key'] as String,
        problem: e['problem'] as String?,
        problemCode: e['problemCode'] as String?,
      ),
    );
  }

  static int? _goodsCost(Product? product, num? quantity) {
    if (product == null) return null;
    if (!product.tracksStock) return 0;
    if (product.costPrice == null || quantity == null) return null;
    return (product.costPrice! * quantity).round();
  }

  /// Send what is waiting. Stops at the first lost connection; a record the
  /// server refuses is kept, with the reason, for the owner to decide.
  Future<SyncResult> syncPending() async {
    await _loadQueue();
    var sent = 0;
    var refused = 0;
    for (final entry in [..._mine]) {
      if (entry['problem'] != null) continue;
      try {
        await api.post(_path(entry), entry['body'], entry['key'] as String, recordTimeout);
        _queue.remove(entry);
        sent++;
      } on ApiException catch (e) {
        if (e.isNetwork) {
          await _saveQueue();
          return SyncResult(sent: sent, refused: refused, offline: true);
        }
        if (e.status == 401) rethrow;
        entry['problem'] = e.message;
        entry['problemCode'] = e.code;
        refused++;
      }
    }
    await _saveQueue();
    return SyncResult(sent: sent, refused: refused);
  }

  /// Send a refused record again; with [allowNegativeStock], even though the
  /// stock on the server says the goods are not there (they were sold).
  Future<void> retryPending(String key, {bool allowNegativeStock = false}) async {
    await _loadQueue();
    final entry = _queue.firstWhere((e) => e['key'] == key);
    final path = _path(entry);
    final body = {
      ...(entry['body'] as Map).cast<String, dynamic>(),
      if (allowNegativeStock && path == '/transactions') 'allowNegativeStock': true,
    };
    try {
      final data = await api.post(path, body, key, recordTimeout) as Map;
      _queue.remove(entry);
      await _saveQueue();
      if (path == '/transactions') _addServerTransaction(data);
    } on ApiException catch (e) {
      if (!e.isNetwork) {
        entry['problem'] = e.message;
        entry['problemCode'] = e.code;
        await _saveQueue();
      }
      rethrow;
    }
  }

  static String _path(Map<String, dynamic> entry) => entry['path'] as String? ?? '/transactions';

  /// Sends a cash payment ([path] is the mark-paid or account-payment
  /// endpoint). Without a connection it is kept on the phone, like a sale,
  /// and sent later under the same Idempotency-Key; then this returns null.
  Future<Map<String, dynamic>?> payOrKeep(
    String path,
    Map<String, dynamic> body, {
    required String description,
    required int amountPaisa,
    required bool moneyIn,
    required DateTime now,
  }) async {
    final key = ApiClient.newKey();
    try {
      return ((await api.post(path, body, key, recordTimeout)) as Map).cast<String, dynamic>();
    } on ApiException catch (e) {
      if (!e.isNetwork) rethrow;
      await _loadQueue();
      _queue.add({
        'key': key,
        'userId': userId,
        'path': path,
        'body': body,
        'payment': {
          'description': description,
          'amountPaisa': amountPaisa,
          'moneyIn': moneyIn,
          'at': now.toUtc().toIso8601String(),
        },
      });
      await _saveQueue();
      _merge();
      return null;
    }
  }

  /// Drop a record that was never sent, and undo its stock change here.
  Future<void> discardPending(String key) async {
    await _loadQueue();
    final entry = _queue.where((e) => e['key'] == key).firstOrNull;
    if (entry == null) return;
    final t = _pendingTransaction(entry);
    _queue.remove(entry);
    await _saveQueue();
    if (t.pending?.needsAttention != true) _moveLocalStock(t, undo: true);
    _merge();
  }

  /// Stock on the phone follows an unsent sale (out) or purchase (in).
  void _moveLocalStock(BusinessTransaction t, {bool undo = false}) {
    final id = t.productId;
    final quantity = t.quantity;
    if (id == null || quantity == null) return;
    final index = _products.indexWhere((p) => p.id == id);
    if (index == -1 || !_products[index].tracksStock) return;
    var delta = t.type == TransactionType.sale ? -quantity : quantity;
    if (undo) delta = -delta;
    _products = [..._products];
    _products[index] = _products[index].copyWith(stock: roundQty(_products[index].stock + delta));
  }

  /// The server's records with the unsent ones, newest first.
  void _merge() {
    _transactions = [...pending, ..._server]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  List<BusinessTransaction> _server = [];

  // ---- saved copy, for starting without signal ----

  Future<void> _saveSnapshot() => local.saveSnapshot({
    'userId': userId,
    'user': user?.toJson(),
    'savedAt': DateTime.now().toUtc().toIso8601String(),
    'business': _rawBusiness,
    'products': _rawProducts,
    'transactions': _rawTransactions.length > 1500 ? _rawTransactions.sublist(0, 1500) : _rawTransactions,
    'dashboard': _rawDashboard,
  });

  /// Show the copy saved last time, when the server cannot be reached at
  /// launch. Returns whose it is, or null when there is none.
  Future<SignedInUser?> loadSnapshot() async {
    final s = await local.snapshot();
    if (s == null || s['user'] is! Map || s['business'] == null) return null;
    user = SignedInUser.fromJson((s['user'] as Map).cast());
    await _loadQueue();
    _applyBusiness((s['business'] as Map).cast());
    _applyProducts(s['products'] as List);
    _applyTransactions(s['transactions'] as List);
    if (s['dashboard'] is Map) _applyDashboard((s['dashboard'] as Map).cast());
    // The copy holds the server's stock; unsent records move it here again.
    for (final t in pending) {
      if (t.pending?.needsAttention != true) _moveLocalStock(t);
    }
    _merge();
    return user;
  }

  /// When the copy shown was saved, or null.
  Future<DateTime?> snapshotTime() async {
    final s = await local.snapshot();
    final at = s?['savedAt'] as String?;
    return at == null ? null : DateTime.parse(at).toLocal();
  }

  void _applyBusiness(Map<String, dynamic> j) {
    _rawBusiness = j;
    _business = _businessFrom(j);
  }

  void _applyProducts(List<dynamic> list) {
    _rawProducts = list;
    _products = [for (final p in list) productFrom((p as Map).cast())];
  }

  void _applyTransactions(List<dynamic> list) {
    _rawTransactions = list;
    _server = [for (final t in list) _transactionFrom((t as Map).cast())]
      ..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
  }

  void _applyDashboard(Map<String, dynamic> dashboard) {
    _rawDashboard = dashboard;
    final collect = dashboard['toCollect'] as Map;
    final pay = dashboard['toPay'] as Map;
    _outstanding = Outstanding(
      toCollectPaisa: collect['amountPaisa'] as int,
      invoiceCount: collect['invoiceCount'] as int,
      toPayPaisa: pay['amountPaisa'] as int,
      billCount: pay['billCount'] as int,
      overduePaisa: collect['overduePaisa'] as int? ?? 0,
      overdueCustomers: collect['overdueCustomers'] as int? ?? 0,
    );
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
      _applyBusiness(((await api.get('/business')) as Map).cast());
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
    _applyBusiness((data as Map).cast());
    return _business!;
  }

  Future<BusinessProfile> updateBusiness({String? name, String? ownerName, String? location}) async {
    final data = await api.patch('/business', {
      'name': ?name,
      'ownerName': ?ownerName,
      'location': ?location,
    });
    _applyBusiness((data as Map).cast());
    return _business!;
  }

  /// Sends what is waiting on the phone first, then reloads everything.
  @override
  Future<void> refresh() async {
    if (_business == null && await loadBusiness() == null) return;
    await _loadQueue();
    if (_mine.isNotEmpty) await syncPending();
    final results = await Future.wait([
      api.get('/products'),
      _loadTransactions(),
      api.get('/reports/dashboard'),
    ]);
    _applyProducts(results[0] as List);
    _applyTransactions(results[1] as List);
    _applyDashboard((results[2] as Map).cast());
    // Records still waiting (no connection mid-way, or refused) keep their
    // stock change on the phone.
    for (final t in pending) {
      if (t.pending?.needsAttention != true) _moveLocalStock(t);
    }
    _merge();
    await _saveSnapshot();
  }

  Future<List<dynamic>> _loadTransactions() async {
    final since = DateTime.now().toUtc().subtract(const Duration(days: historyDays));
    final all = <dynamic>[];
    String? cursor;
    for (var page = 0; page < 20; page++) {
      final data = await api.get('/transactions', query: {
        'from': since.toIso8601String(),
        'limit': '200',
        'cursor': ?cursor,
      }) as Map;
      all.addAll(data['items'] as List);
      cursor = data['nextCursor'] as String?;
      if (cursor == null) break;
    }
    return all;
  }

  /// Saves on the server; without a connection, keeps it on the phone (its
  /// [BusinessTransaction.pending] is set) to be sent later.
  @override
  Future<BusinessTransaction> recordDraft(TransactionDraft draft, DateTime now) async {
    final unit = draft.unit;
    final body = <String, dynamic>{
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
      if (draft.allowNegativeStock) 'allowNegativeStock': true,
    };
    final key = ApiClient.newKey();
    try {
      final data = await api.post('/transactions', body, key, recordTimeout) as Map;
      return _addServerTransaction(data);
    } on ApiException catch (e) {
      if (!e.isNetwork) rethrow;
      await _loadQueue();
      final entry = {'key': key, 'userId': userId, 'body': body};
      _queue.add(entry);
      await _saveQueue();
      final t = _pendingTransaction(entry);
      _moveLocalStock(t);
      _merge();
      return t;
    }
  }

  BusinessTransaction _addServerTransaction(Map data) {
    final raw = (data['transaction'] as Map).cast<String, dynamic>();
    final transaction = _transactionFrom(raw);
    _rawTransactions = [raw, ..._rawTransactions];
    _server = [transaction, ..._server]..sort((a, b) => b.occurredAt.compareTo(a.occurredAt));
    final product = data['product'];
    if (product is Map) _replaceProduct(productFrom(product.cast()));
    _merge();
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
    final waiting = transaction.pending;
    if (waiting != null) return discardPending(waiting.key);
    await api.delete('/transactions/${transaction.id}');
    _server = [..._server]..removeWhere((t) => t.id == transaction.id);
    _rawTransactions = [..._rawTransactions]..removeWhere((t) => (t as Map)['id'] == transaction.id);
    _merge();
    // Deleting a sale or purchase moves stock back.
    if (transaction.productId != null) {
      final data = await api.get('/products/${transaction.productId}');
      _replaceProduct(productFrom((data as Map).cast()));
    }
  }

  /// Reload only the products (after a dealer order, an import …).
  Future<void> refreshProducts() async {
    _applyProducts(await api.get('/products') as List);
    for (final t in pending) {
      if (t.pending?.needsAttention != true) _moveLocalStock(t);
    }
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
    cost: j['costPaisa'] == null ? null : ((j['costPaisa'] as int) / 100).round(),
    stockPart: (((j['stockPaisa'] as int?) ?? 0) / 100).round(),
  );
}

/// "3.000" → 3, "2.500" → 2.5.
num? parseQty(String? text) {
  if (text == null) return null;
  final value = num.parse(text);
  return value == value.truncate() ? value.toInt() : value;
}
