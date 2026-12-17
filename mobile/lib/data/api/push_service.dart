import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'invoice_api.dart';

/// Firebase Cloud Messaging: registers this phone with the backend so it
/// gets "bill received" and "invoice paid" pushes. Android and iOS only;
/// any failure leaves the app working without push.
class PushService {
  PushService(this.invoices, {this.demoChanges});

  final InvoiceApi invoices;

  /// The demo build: what the demo server's customers and dealers do arrives here instead.
  final Stream<void>? demoChanges;
  StreamSubscription<void>? _demo;
  String? _token;
  StreamSubscription<String>? _refresh;
  StreamSubscription<RemoteMessage>? _messages;

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);

  static String get _platform => defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';

  /// [onMessage] runs for pushes that arrive while the app is open.
  Future<void> start({required void Function(RemoteMessage message) onMessage}) async {
    final demo = demoChanges;
    if (demo != null) {
      _demo ??= demo.listen((_) => onMessage(const RemoteMessage()));
      return;
    }
    if (!supported || _token != null) return;
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      // The backend sends to FCM registration tokens (firebase-admin). The
      // newer register()/onRegistered gives an installation ID instead.
      // ignore: deprecated_member_use
      final token = await messaging.getToken();
      if (token == null) return;
      await invoices.registerDevice(token, _platform);
      _token = token;
      // ignore: deprecated_member_use
      _refresh = messaging.onTokenRefresh.listen((fresh) async {
        _token = fresh;
        try {
          await invoices.registerDevice(fresh, _platform);
        } catch (_) {}
      });
      _messages = FirebaseMessaging.onMessage.listen(onMessage);
    } catch (error) {
      debugPrint('Push notifications are off: $error');
    }
  }

  /// On sign-out: this phone stops getting the account's pushes.
  Future<void> stop() async {
    await _demo?.cancel();
    _demo = null;
    await _refresh?.cancel();
    await _messages?.cancel();
    _refresh = _messages = null;
    final token = _token;
    _token = null;
    if (token == null) return;
    try {
      await invoices.unregisterDevice(token);
    } catch (_) {}
  }
}
