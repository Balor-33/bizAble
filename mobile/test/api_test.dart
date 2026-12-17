import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';

import 'package:biz_able_mobile/app/app_state.dart';
import 'package:biz_able_mobile/app/biz_able_app.dart';
import 'package:biz_able_mobile/data/api/api_client.dart';
import 'package:biz_able_mobile/data/api/backend.dart';
import 'package:biz_able_mobile/data/api/token_store.dart';
import 'package:biz_able_mobile/domain/business_transaction.dart';
import 'package:biz_able_mobile/domain/transaction_draft.dart';

/// A small stand-in for the BizAble API: just the routes the app calls.
class FakeApi {
  final requests = <http.Request>[];
  Map<String, dynamic>? business;
  String validToken = 'access-1';
  var stock = '9.000';
  final transactions = <Map<String, dynamic>>[];
  Map<String, dynamic>? savedPreferences;

  /// No connection: every request fails as on a phone without signal.
  bool offline = false;

  /// Cash payments the server took on invoice i1.
  final payments = <int>[];
  final _seenKeys = <String, http.Response>{};

  Map<String, dynamic> _product() => {
    'id': 'p1',
    'name': 'Woven coin purse',
    'pricePaisa': 55000,
    'unit': 'pcs',
    'tracksStock': true,
    'stock': stock,
    'lowStockThreshold': '5.000',
    'isLowStock': false,
    'imageUrl': null,
    'archived': false,
  };

  Map<String, dynamic> _auth(String access, {bool guest = true}) => {
    'accessToken': access,
    'refreshToken': 'refresh-$access',
    'expiresIn': 900,
    'user': {'id': 'u1', 'name': guest ? 'Guest' : 'Sarita', 'email': null, 'isGuest': guest},
    'isNewUser': false,
  };

  http.Response _json(Object? body, [int status = 200]) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );

  http.Response _error(int status, String code, String message) =>
      _json({'error': {'code': code, 'message': message}}, status);

  late final client = MockClient((request) async {
    if (offline) throw http.ClientException('no route to host');
    requests.add(request);
    final key = request.headers['Idempotency-Key'];
    if (key != null && _seenKeys.containsKey(key)) return _seenKeys[key]!;
    final path = request.url.path.replaceFirst('/v1', '');
    final body = request.body.isEmpty ? null : jsonDecode(request.body);
    final route = '${request.method} $path';

    if (route == 'POST /auth/guest') return _json(_auth(validToken));
    if (route == 'POST /auth/refresh') {
      if (body['refreshToken'] != 'refresh-old') return _error(401, 'unauthorized', 'Please sign in again.');
      validToken = 'access-2';
      return _json(_auth(validToken));
    }
    if (request.headers['Authorization'] != 'Bearer $validToken') {
      return _error(401, 'unauthorized', 'Please sign in again.');
    }
    switch (route) {
      case 'GET /me':
        return _json({'id': 'u1', 'name': 'Guest', 'email': null, 'isGuest': true});
      case 'GET /me/preferences':
        return _json({'language': 'en', 'textSize': 120, 'onboardingCompleted': true});
      case 'PUT /me/preferences':
        savedPreferences = body as Map<String, dynamic>;
        return _json(body);
      case 'GET /business':
        return business == null
            ? _error(404, 'business_required', 'Create your business first.')
            : _json(business);
      case 'POST /business':
        business = {
          'id': 'b1',
          'name': body['name'],
          'ownerName': body['ownerName'],
          'location': body['location'],
          'currency': 'NPR',
          'timezone': 'Asia/Kathmandu',
          'isSample': body['withSampleData'],
        };
        return _json(business, 201);
      case 'GET /products':
        return _json([_product()]);
      case 'POST /invoices/i1/mark-paid':
        payments.add(body['amountPaisa'] as int);
        return _json({'id': 'i1', 'status': 'unpaid'});
      case 'GET /transactions':
        return _json({'items': transactions, 'nextCursor': null});
      case 'POST /transactions':
        final quantity = num.parse('${body['quantity']}');
        stock = (num.parse(stock) - quantity).toStringAsFixed(3);
        final t = {
          'id': 't${transactions.length + 1}',
          'type': body['type'],
          'description': body['description'],
          'category': body['category'],
          'amountPaisa': body['amountPaisa'],
          'occurredAt': body['occurredAt'],
          'quantity': '$quantity.000',
          'unit': body['unit'],
          'unitPricePaisa': body['unitPricePaisa'],
          'paymentMethod': body['paymentMethod'],
          'productId': body['productId'],
          'invoiceId': null,
          'source': 'manual',
          'createdAt': body['occurredAt'],
        };
        transactions.insert(0, t);
        final response = _json({'transaction': t, 'product': _product()}, 201);
        if (key != null) _seenKeys[key] = response;
        return response;
      case 'GET /reports/dashboard':
        return _json({
          'toCollect': {'amountPaisa': 250050, 'invoiceCount': 2},
          'toPay': {'amountPaisa': 99000, 'billCount': 1},
        });
      case 'GET /notifications':
        return _json({'items': [], 'unreadCount': 3});
    }
    return _error(404, 'not_found', 'No route $route');
  });
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('An expired sign-in is renewed once and the request retried', () async {
    final fake = FakeApi()..validToken = 'access-2';
    final tokens = TokenStore();
    await tokens.save('access-old', 'refresh-old');
    final api = ApiClient(baseUrl: 'http://api.test', tokens: tokens, client: fake.client);

    final me = await api.get('/me');

    expect(me['name'], 'Guest');
    expect(tokens.accessToken, 'access-2');
    expect(fake.requests.map((r) => '${r.method} ${r.url.path}'), [
      'GET /v1/me',
      'POST /v1/auth/refresh',
      'GET /v1/me',
    ]);
  });

  test('A retried create keeps its Idempotency-Key', () async {
    final fake = FakeApi()
      ..validToken = 'access-2'
      ..business = {};
    final tokens = TokenStore();
    await tokens.save('access-old', 'refresh-old');
    final api = ApiClient(baseUrl: 'http://api.test', tokens: tokens, client: fake.client);

    await expectLater(api.post('/nowhere', {}), throwsA(isA<ApiException>()));

    final posts = fake.requests.where((r) => r.url.path == '/v1/nowhere').toList();
    expect(posts, hasLength(2));
    expect(posts[0].headers['Idempotency-Key'], isNotEmpty);
    expect(posts[1].headers['Idempotency-Key'], posts[0].headers['Idempotency-Key']);
  });

  test('Server errors and lost connections become readable messages', () async {
    final tokens = TokenStore();
    final failing = ApiClient(
      baseUrl: 'http://api.test',
      tokens: tokens,
      client: MockClient((_) async => throw http.ClientException('no route to host')),
    );
    await expectLater(
      failing.get('/business'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'offline')),
    );

    final fake = FakeApi();
    await tokens.save(fake.validToken, 'refresh-x');
    final api = ApiClient(baseUrl: 'http://api.test', tokens: tokens, client: fake.client);
    await expectLater(
      api.get('/business'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.status, 'status', 404)
            .having((e) => e.code, 'code', 'business_required')
            .having((e) => e.message, 'message', 'Create your business first.'),
      ),
    );
  });

  testWidgets('A guest sets up their own shop on the server', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final fake = FakeApi();
    final appState = AppState(
      backend: Backend.connect(baseUrl: 'http://api.test', client: fake.client),
    );
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await appState.start();
    await tester.pumpAndSettle();

    Future<void> tapText(String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await tapText('Continue');
    await tapText('Continue');
    await tapText('Continue as guest');

    // No sample shop: the guest names their own business first.
    expect(appState.onboarded, isFalse);
    expect(find.text('Business name'), findsOneWidget);
    await appState.createBusiness(name: 'Sarita Handicrafts', ownerName: 'Sarita', location: 'Pokhara');
    await tester.pumpAndSettle();

    expect(appState.onboarded, isTrue);
    expect(fake.business?['isSample'], isFalse);
    expect(find.text('To collect'), findsOneWidget);
    expect(find.text('रु 2,500.50'), findsOneWidget);
    expect(find.text('Guest · Sarita Handicrafts'), findsOneWidget);
    expect(appState.products.single.stock, 9);
    expect(appState.unreadNotifications, 3);

    // A product sale is sent in paisa and the stock comes back from the server.
    await appState.recordDraft(
      const TransactionDraft(
        type: TransactionType.sale,
        description: '2 × Woven coin purse',
        category: 'Sale',
        amount: 1100,
        quantity: 2,
        unit: 'item',
        unitPrice: 550,
        paymentMethod: 'Cash',
        productId: 'p1',
      ),
    );
    final sent = jsonDecode(fake.requests.lastWhere((r) => r.url.path == '/v1/transactions' && r.method == 'POST').body);
    expect(sent['amountPaisa'], 110000);
    expect(sent['unitPricePaisa'], 55000);
    expect(sent.containsKey('unit'), isFalse, reason: '"item" is not one of the API units');
    expect(sent.containsKey('allowNegativeStock'), isFalse, reason: 'only a sale the owner chose to record anyway');
    expect(appState.products.single.stock, 7);
    expect(appState.transactions.first.amount, 1100);

    // "Record anyway": a sale of more than the stock count tells the server so.
    await appState.recordDraft(
      const TransactionDraft(
        type: TransactionType.sale,
        description: '12 × Woven coin purse',
        category: 'Sale',
        amount: 6600,
        quantity: 12,
        unitPrice: 550,
        paymentMethod: 'Cash',
        productId: 'p1',
        allowNegativeStock: true,
      ),
    );
    final anyway = jsonDecode(fake.requests.lastWhere((r) => r.url.path == '/v1/transactions' && r.method == 'POST').body);
    expect(anyway['allowNegativeStock'], isTrue);

    // Preferences are saved to the account shortly after a change.
    appState.changeTextSize(10);
    await tester.pump(const Duration(seconds: 1));
    expect(fake.savedPreferences?['textSize'], 110);
    expect(fake.savedPreferences?['onboardingCompleted'], isTrue);
  });

  testWidgets('A saved sign-in opens straight to the dashboard', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);
    final fake = FakeApi()
      ..business = {
        'id': 'b1',
        'name': 'Himal Momo',
        'ownerName': 'Pemba Sherpa',
        'location': 'Kathmandu',
        'currency': 'NPR',
        'timezone': 'Asia/Kathmandu',
        'isSample': false,
      };
    FlutterSecureStorage.setMockInitialValues({
      'access_token': fake.validToken,
      'refresh_token': 'refresh-old',
    });
    final appState = AppState(
      backend: Backend.connect(baseUrl: 'http://api.test', client: fake.client),
    );
    await tester.pumpWidget(BizAbleApp(appState: appState));
    await appState.start();
    await tester.pumpAndSettle();

    expect(appState.status, AppStatus.ready);
    expect(appState.onboarded, isTrue);
    expect(appState.textSize, 120, reason: 'preferences come from the account');
    expect(find.text('Quick actions'), findsOneWidget);
  });

  testWidgets('Without signal a sale waits on the phone and is sent once later', (tester) async {
    final fake = FakeApi()
      ..business = {
        'id': 'b1',
        'name': 'Himal Momo',
        'ownerName': 'Pemba Sherpa',
        'location': 'Kathmandu',
        'currency': 'NPR',
        'timezone': 'Asia/Kathmandu',
        'isSample': false,
      };
    FlutterSecureStorage.setMockInitialValues({
      'access_token': fake.validToken,
      'refresh_token': 'refresh-old',
    });
    AppState open() => AppState(backend: Backend.connect(baseUrl: 'http://api.test', client: fake.client));
    const sale = TransactionDraft(
      type: TransactionType.sale,
      description: '2 × Woven coin purse',
      category: 'Sale',
      amount: 1100,
      quantity: 2,
      unitPrice: 550,
      paymentMethod: 'Cash',
      productId: 'p1',
    );

    final first = open();
    await first.start();
    expect(first.offline, isFalse);

    fake.offline = true;
    final saved = await first.recordDraft(sale);
    expect(saved.isPending, isTrue);
    expect(first.offline, isTrue);
    expect(first.pendingRecords, hasLength(1));
    expect(first.products.single.stock, 7, reason: 'stock follows the sale on the phone');
    expect(first.transactions.first.description, '2 × Woven coin purse');
    first.dispose();

    // The phone restarts, still without signal: it opens on the saved copy.
    final second = open();
    await second.start();
    expect(second.status, AppStatus.ready);
    expect(second.onboarded, isTrue);
    expect(second.offline, isTrue);
    expect(second.business.name, 'Himal Momo');
    expect(second.pendingRecords, hasLength(1));
    expect(second.products.single.stock, 7);

    // Back online: sent, and sending again cannot save it twice.
    fake.offline = false;
    await second.trySync();
    expect(second.offline, isFalse);
    expect(second.pendingRecords, isEmpty);
    expect(fake.transactions, hasLength(1));
    expect(fake.stock, '7.000');
    expect(second.transactions.single.isPending, isFalse);

    // A cash payment taken without signal waits too, and is sent once.
    fake.offline = true;
    final answer = await second.payOrKeep(
      '/invoices/i1/mark-paid',
      {'method': 'cash', 'amountPaisa': 50000},
      description: 'Cash रु 500 from Hari for INV-0002',
      amountPaisa: 50000,
      moneyIn: true,
    );
    expect(answer, isNull);
    expect(second.offline, isTrue);
    expect(second.pendingRecords.single.description, 'Cash रु 500 from Hari for INV-0002');
    expect(second.pendingRecords.single.amount, 500);
    fake.offline = false;
    await second.trySync();
    await second.trySync();
    expect(fake.payments, [50000]);
    expect(second.pendingRecords, isEmpty);
    second.dispose();
  });
}
