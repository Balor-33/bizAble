import 'package:http/http.dart' as http;

import '../demo/demo_server.dart';
import 'api_business_repository.dart';
import 'api_client.dart';
import 'api_config.dart';
import 'auth_service.dart';
import 'invoice_api.dart';
import 'push_service.dart';
import 'shop_api.dart';
import 'token_store.dart';

/// The connection to the BizAble API, shared by the whole app.
class Backend {
  Backend._(this.api, {this.demo})
    : auth = AuthService(api, demo: demo != null),
      repository = ApiBusinessRepository(api),
      invoices = InvoiceApi(api),
      shop = ShopApi(api) {
    push = PushService(invoices, demoChanges: demo?.changes);
  }

  /// [client] is for tests.
  factory Backend.connect({String? baseUrl, TokenStore? tokens, http.Client? client}) => Backend._(
    ApiClient(baseUrl: baseUrl ?? ApiConfig.baseUrl, tokens: tokens ?? TokenStore(), client: client),
  );

  /// The demo build: the API answered on the phone from a sample shop, with no internet.
  factory Backend.demo([DemoServer? server]) {
    final demo = server ?? DemoServer();
    return Backend._(
      ApiClient(baseUrl: 'https://demo.bizable.local', tokens: MemoryTokenStore(), client: demo),
      demo: demo,
    );
  }

  final ApiClient api;

  /// Set in the demo build: lets a screen play the customer or eSewa.
  final DemoServer? demo;
  final AuthService auth;
  final ApiBusinessRepository repository;
  final InvoiceApi invoices;
  final ShopApi shop;
  late final PushService push;

  Future<Map<String, dynamic>> preferences() async =>
      ((await api.get('/me/preferences')) as Map).cast<String, dynamic>();

  Future<void> savePreferences(Map<String, dynamic> prefs) => api.put('/me/preferences', prefs);
}
