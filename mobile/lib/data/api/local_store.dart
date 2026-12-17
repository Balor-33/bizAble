import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// What the app keeps on the phone between runs, besides the sign-in:
///
/// * records saved while offline, waiting to be sent ([pending]);
/// * a copy of what was last loaded ([snapshot]), so the app opens and
///   shows the shop without signal.
///
/// Both are kept in the Keystore / Keychain with the sign-in tokens: they
/// hold customers' and the shop's figures.
class LocalStore {
  LocalStore(this._storage);

  final FlutterSecureStorage _storage;

  static const _pendingKey = 'pending_records_v1';
  static const _snapshotKey = 'snapshot_v1';

  Future<List<Map<String, dynamic>>> pending() async => _list(await _read(_pendingKey));

  Future<void> savePending(List<Map<String, dynamic>> entries) =>
      entries.isEmpty ? _delete(_pendingKey) : _write(_pendingKey, jsonEncode(entries));

  Future<Map<String, dynamic>?> snapshot() async {
    final text = await _read(_snapshotKey);
    if (text == null) return null;
    try {
      return (jsonDecode(text) as Map).cast<String, dynamic>();
    } catch (_) {
      return null;
    }
  }

  Future<void> saveSnapshot(Map<String, dynamic> data) => _write(_snapshotKey, jsonEncode(data));

  /// On sign-out. Unsent records are kept unless [everything]: they belong
  /// to the account and go out when it signs in again.
  Future<void> clear({bool everything = false}) async {
    await _delete(_snapshotKey);
    if (everything) await _delete(_pendingKey);
  }

  static List<Map<String, dynamic>> _list(String? text) {
    if (text == null) return [];
    try {
      return [for (final e in jsonDecode(text) as List) (e as Map).cast<String, dynamic>()];
    } catch (_) {
      return [];
    }
  }

  // Storage can fail (a locked Keystore, a browser without crypto); the app
  // keeps working without the copy.
  Future<String?> _read(String key) async {
    try {
      return await _storage.read(key: key);
    } catch (e) {
      debugPrint('Local copy not read: $e');
      return null;
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } catch (e) {
      debugPrint('Local copy not saved: $e');
    }
  }

  Future<void> _delete(String key) async {
    try {
      await _storage.delete(key: key);
    } catch (e) {
      debugPrint('Local copy not removed: $e');
    }
  }
}
