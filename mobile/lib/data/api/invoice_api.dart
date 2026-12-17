import '../../domain/invoice.dart';
import 'api_client.dart';

/// Invoices (sales to customers), bills (from dealers), payments and
/// notifications. Invoices and bills need a Google account: a guest gets
/// `google_required`.
class InvoiceApi {
  InvoiceApi(this.api);

  final ApiClient api;

  static Invoice _invoice(dynamic j) => Invoice.fromJson((j as Map).cast());

  // ---- Invoices ----

  Future<List<Invoice>> invoices({String? status, bool overdue = false}) async {
    final data = await api.get(
      '/invoices',
      query: {'limit': '200', 'status': ?status, if (overdue) 'overdue': 'true'},
    ) as Map;
    return [for (final j in data['items'] as List) _invoice(j)];
  }

  Future<Invoice> invoice(String id) async =>
      _invoice(await api.get('/invoices/$id'));

  /// Saves a new invoice; [issue] numbers it and takes products out of stock.
  /// A [cashSale] is issued and marked paid in cash at once, and needs no
  /// customer (it is then billed to "Cash customer").
  Future<Invoice> createInvoice({
    String? customerName,
    String? customerPhone,
    bool cashSale = false,
    required List<InvoiceLineDraft> lines,
    Discount? discount,
    String? note,
    bool issue = true,
    DateTime? dueOn,
  }) async {
    final data = await api.post('/invoices', {
      if (customerName != null && customerName.trim().isNotEmpty)
        'customer': {
          'name': customerName.trim(),
          if (customerPhone != null && customerPhone.trim().isNotEmpty) 'phone': customerPhone.trim(),
        },
      'cashSale': cashSale,
      'lines': [for (final l in lines) l.toJson()],
      if (discount != null)
        'discount': {
          'type': discount.type,
          'value': ?discount.value,
          'valuePaisa': ?discount.valuePaisa,
        },
      if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
      'issue': issue,
      if (dueOn != null && !cashSale) 'dueOn': dayString(dueOn),
    }) as Map;
    return _invoice(data['invoice'] ?? data);
  }

  /// Moves the day an unpaid invoice should be paid by.
  Future<Invoice> setDueDate(String id, DateTime dueOn) async =>
      _invoice(await api.patch('/invoices/$id', {'dueOn': dayString(dueOn)}));

  Future<Invoice> issue(String id) async =>
      _invoice(await api.post('/invoices/$id/issue', {}));

  Future<Invoice> cancel(String id) async =>
      _invoice(await api.post('/invoices/$id/cancel'));

  /// Paid in cash: everything owed, or [amountPaisa] of it.
  Future<Invoice> markPaid(String id, {int? amountPaisa}) async => _invoice(
    await api.post('/invoices/$id/mark-paid', {'method': 'cash', 'amountPaisa': ?amountPaisa}),
  );

  /// The message to share and the pay link inside it.
  Future<({String text, String payUrl})> share(
    String id, {
    bool demoMessenger = false,
  }) async {
    final data = await api.post('/invoices/$id/share', {
      'channel': demoMessenger ? 'demo_messenger' : 'native',
    }) as Map;
    return (text: data['text'] as String, payUrl: data['payUrl'] as String);
  }

  // ---- Returns ----

  /// Records a return on an invoice ([bill] false: the customer brings goods back) or a bill
  /// ([bill] true: goods go back to the dealer). [lines] maps line ids to quantities.
  /// [refundMethod] ("Cash" or "eSewa") is needed once it was paid.
  Future<
    ({
      Invoice invoice,
      ReturnRecord record,
      String? messageText,
      bool customerMessaged,
    })
  >
  createReturn(
    String id, {
    required bool bill,
    required Map<String, String> lines,
    String? refundMethod,
    String? reason,
  }) async {
    final data = await api.post('/${bill ? 'bills' : 'invoices'}/$id/returns', {
      'lines': [
        for (final e in lines.entries) {'lineId': e.key, 'quantity': e.value},
      ],
      'refundMethod': ?refundMethod,
      if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim(),
    }) as Map;
    return (
      invoice: _invoice(data['invoice']),
      record: ReturnRecord.fromJson((data['returnRecord'] as Map).cast()),
      messageText: data['messageText'] as String?,
      customerMessaged: data['customerMessaged'] as bool? ?? false,
    );
  }

  // ---- Bills ----

  Future<List<Invoice>> bills({String? status}) async {
    final data = await api.get('/bills', query: {'status': ?status}) as Map;
    return [for (final j in data['items'] as List) _invoice(j)];
  }

  Future<Invoice> bill(String id) async =>
      _invoice(await api.get('/bills/$id'));

  /// Accepts a bill: puts its lines into stock and, with [payNow], starts
  /// an eSewa payment.
  Future<({Invoice bill, Checkout? payment})> accept(
    String id,
    List<AcceptLine> lines, {
    bool payNow = false,
  }) async {
    final data = await api.post('/bills/$id/accept', {
      'lines': [for (final l in lines) l.toJson()],
      'payNow': payNow,
    }) as Map;
    final payment = data['payment'];
    return (
      bill: _invoice(data['bill']),
      payment: payment == null
          ? null
          : Checkout.fromJson((payment as Map).cast()),
    );
  }

  Future<Invoice> reject(String id, String reason) async =>
      _invoice(await api.post('/bills/$id/reject', {'reason': reason}));

  Future<Invoice> markBillPaid(String id, {int? amountPaisa}) async => _invoice(
    await api.post('/bills/$id/mark-paid', {'method': 'cash', 'amountPaisa': ?amountPaisa}),
  );

  /// Starts an eSewa payment for a bill. [intent] opens the eSewa app on a phone.
  Future<Checkout> payBill(String id, {bool intent = false}) async {
    final data = await api.post(
      '/bills/$id/payments/esewa${intent ? '?flow=intent' : ''}',
    );
    return Checkout.fromJson((data as Map).cast());
  }

  /// pending, completed, failed, …
  Future<String> paymentStatus(String paymentId) async {
    final data = await api.get('/payments/$paymentId') as Map;
    return data['status'] as String;
  }

  // ---- Notifications and push ----

  Future<({List<AppNotification> items, int unread})> notifications() async {
    final data = await api.get('/notifications') as Map;
    return (
      items: [
        for (final j in data['items'] as List)
          AppNotification.fromJson((j as Map).cast()),
      ],
      unread: data['unreadCount'] as int,
    );
  }

  Future<void> markRead(String id) => api.post('/notifications/$id/read');

  Future<void> markAllRead() => api.post('/notifications/read-all');

  Future<void> registerDevice(String token, String platform) =>
      api.post('/devices', {'token': token, 'platform': platform});

  Future<void> unregisterDevice(String token) =>
      api.delete('/devices/${Uri.encodeComponent(token)}');
}

/// 2026-12-17: a calendar day as the backend takes it.
String dayString(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
