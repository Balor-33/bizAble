import 'dart:math';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Sign-in tokens and this install's guest id, in the Keystore / Keychain.
///
/// The Keystore can fail to read what it wrote (after a backup is restored on another
/// phone, or an Android update): then the app starts signed out instead of stopping.
class TokenStore {
  TokenStore([FlutterSecureStorage? storage])
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Shared with [LocalStore], which keeps unsent records and a saved copy there.
  FlutterSecureStorage get storage => _storage;
  String? _access;
  String? _refresh;

  String? get accessToken => _access;
  String? get refreshToken => _refresh;

  Future<void> load() async {
    try {
      _access = await _storage.read(key: 'access_token');
      _refresh = await _storage.read(key: 'refresh_token');
    } catch (e) {
      // Unreadable: signed out. What can't be read is cleared, so it is not tried again.
      debugPrint('Saved sign-in could not be read: $e');
      _access = _refresh = null;
      try {
        await _storage.deleteAll();
      } catch (_) {}
    }
  }

  Future<void> save(String access, String refresh) async {
    _access = access;
    _refresh = refresh;
    try {
      await _storage.write(key: 'access_token', value: access);
      await _storage.write(key: 'refresh_token', value: refresh);
    } catch (e) {
      // Signed in for this run; the next launch asks again.
      debugPrint('Sign-in not kept on the phone: $e');
    }
  }

  Future<void> clear() async {
    _access = null;
    _refresh = null;
    try {
      await _storage.delete(key: 'access_token');
      await _storage.delete(key: 'refresh_token');
    } catch (e) {
      debugPrint('Saved sign-in not removed: $e');
    }
  }

  String? _deviceId;

  /// A random id for this install, so a guest gets the same account back.
  Future<String> deviceId() async {
    if (_deviceId != null) return _deviceId!;
    try {
      final existing = await _storage.read(key: 'device_id');
      if (existing != null) return _deviceId = existing;
    } catch (e) {
      debugPrint('Install id could not be read: $e');
    }
    final random = Random.secure();
    final id = _deviceId = List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
    try {
      await _storage.write(key: 'device_id', value: id);
    } catch (e) {
      debugPrint('Install id not kept: $e');
    }
    return id;
  }
}

/// Tokens held only while the app runs: the demo build starts signed out on every launch.
class MemoryTokenStore extends TokenStore {
  String? _a;
  String? _r;

  @override
  String? get accessToken => _a;

  @override
  String? get refreshToken => _r;

  @override
  Future<void> load() async {}

  @override
  Future<void> save(String access, String refresh) async {
    _a = access;
    _r = refresh;
  }

  @override
  Future<void> clear() async => _a = _r = null;

  @override
  Future<String> deviceId() async => 'demo-device';
}
