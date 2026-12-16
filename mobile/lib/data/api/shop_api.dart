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
  });

  factory Dealer.fromJson(Map<String, dynamic> j) => Dealer(
    id: j['id'] as String,
    name: j['name'] as String,
    phone: j['phone'] as String?,
    location: j['location'] as String?,
    inPortal: j['inPortal'] as bool,
    productIds: [for (final id in j['productIds'] as List) id as String],
  );

  final String id;
  final String name;
  final String? phone;
  final String? location;

  /// A demo dealer: the order shows up in the dealer portal.
  final bool inPortal;

  /// Products this dealer has billed the shop for before.
  final List<String> productIds;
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

/// Orders to dealers, and CSV import and export.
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
