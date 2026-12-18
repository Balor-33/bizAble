import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'token_store.dart';

/// The backend's error: `{"error": {"code", "message", "fields"}}`.
class ApiException implements Exception {
  ApiException(this.status, this.code, this.message, [this.fields = const {}]);

  final int status;
  final String code;

  /// Written for the person using the app.
  final String message;
  final Map<String, String> fields;

  bool get isNetwork => status == 0;

  @override
  String toString() => message;
}

/// JSON over HTTP to the BizAble API (`/v1`). Adds the sign-in token,
/// renews it once when it has expired, and gives each create request an
/// Idempotency-Key so a retry cannot save it twice.
class ApiClient {
  ApiClient({
    required this.baseUrl,
    required this.tokens,
    http.Client? client,
    this.onSignedOut,
  }) : _http = client ?? http.Client();

  final String baseUrl;
  final TokenStore tokens;
  final http.Client _http;

  /// Called when the session cannot be renewed.
  void Function()? onSignedOut;

  Future<void>? _refreshing;

  /// True while a request has waited more than a few seconds: the server
  /// may be starting up after a quiet spell (Render's free plan sleeps).
  final ValueNotifier<bool> slow = ValueNotifier(false);
  int _waiting = 0;

  /// Long enough for a sleeping server to start.
  static const defaultTimeout = Duration(seconds: 75);

  Uri uri(String path, [Map<String, String>? query]) =>
      Uri.parse('$baseUrl/v1$path').replace(queryParameters: query);

  Future<dynamic> get(String path, {Map<String, String>? query}) =>
      _send('GET', path, query: query);

  /// [key] fixes the Idempotency-Key, for a record sent again later.
  Future<dynamic> post(String path, [Object? body, String? key, Duration? timeout]) =>
      _send('POST', path, body: body, idempotent: true, key: key, timeout: timeout);

  Future<dynamic> put(String path, Object body) => _send('PUT', path, body: body);

  Future<dynamic> patch(String path, Object body) => _send('PATCH', path, body: body);

  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// Requests that need no sign-in (sign-in itself).
  Future<dynamic> postPublic(String path, Object body) =>
      _send('POST', path, body: body, auth: false);

  /// Sends [bytes] as the file field [field] of a multipart form, with [fields] beside it.
  /// Speech goes this way. Short [timeout]s: the caller has a fallback on the phone.
  Future<dynamic> upload(
    String path, {
    required Uint8List bytes,
    required String field,
    required String filename,
    Map<String, String> fields = const {},
    required Duration timeout,
  }) async {
    http.BaseRequest build() => http.MultipartRequest('POST', uri(path))
      ..fields.addAll(fields)
      ..files.add(http.MultipartFile.fromBytes(field, bytes, filename: filename));
    return _decode(await _sendWithRenew(build, timeout));
  }

  /// POSTs JSON and returns the answer's bytes (the voice, as MP3).
  Future<Uint8List> postForBytes(String path, Object body, {required Duration timeout}) async {
    http.BaseRequest build() => http.Request('POST', uri(path))
      ..headers['Content-Type'] = 'application/json'
      ..body = jsonEncode(body);
    final response = await _sendWithRenew(build, timeout);
    if (response.statusCode >= 400) _decode(response);
    return response.bodyBytes;
  }

  Future<http.Response> _sendWithRenew(http.BaseRequest Function() build, Duration timeout) async {
    var response = await _raw(build(), timeout);
    if (response.statusCode == 401 && tokens.refreshToken != null) {
      await renew();
      response = await _raw(build(), timeout);
    }
    return response;
  }

  /// One request with the sign-in token; no "server waking" notice, as these are quick.
  Future<http.Response> _raw(http.BaseRequest request, Duration timeout) async {
    request.headers['Accept'] = 'application/json';
    final token = tokens.accessToken;
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    try {
      final streamed = await _http.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'timeout', 'The server took too long to answer. Please try again.');
    } catch (_) {
      throw ApiException(0, 'offline', 'No connection.');
    }
  }

  Future<dynamic> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    bool idempotent = false,
    bool auth = true,
    String? key,
    Duration? timeout,
  }) async {
    key ??= idempotent ? newKey() : null;
    final wait = timeout ?? defaultTimeout;
    var response = await _once(method, path, query, body, key, auth, wait);
    if (auth && response.statusCode == 401 && tokens.refreshToken != null) {
      await renew();
      response = await _once(method, path, query, body, key, auth, wait);
    }
    return _decode(response);
  }

  Future<http.Response> _once(String method, String path, Map<String, String>? query,
      Object? body, String? key, bool auth, Duration timeout) async {
    final request = http.Request(method, uri(path, query));
    request.headers['Accept'] = 'application/json';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    if (key != null) request.headers['Idempotency-Key'] = key;
    final token = tokens.accessToken;
    if (auth && token != null) request.headers['Authorization'] = 'Bearer $token';
    _waiting++;
    final slowTimer = Timer(const Duration(seconds: 4), () => slow.value = true);
    try {
      final streamed = await _http.send(request).timeout(timeout);
      return await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw ApiException(0, 'timeout', 'The server took too long to answer. Please try again.');
    } catch (_) {
      throw ApiException(0, 'offline', 'No connection. This needs the internet: try again when you have signal. Sales, purchases and cash payments can still be saved offline.');
    } finally {
      slowTimer.cancel();
      if (--_waiting == 0) slow.value = false;
    }
  }

  dynamic _decode(http.Response response) {
    final text = utf8.decode(response.bodyBytes);
    final data = text.isEmpty ? null : jsonDecode(text);
    if (response.statusCode < 400) return data;
    final error = data is Map ? data['error'] : null;
    if (error is Map) {
      final fields = <String, String>{
        for (final e in ((error['fields'] as Map?) ?? {}).entries) '${e.key}': '${e.value}',
      };
      throw ApiException(response.statusCode, '${error['code']}', '${error['message']}', fields);
    }
    throw ApiException(response.statusCode, 'http_${response.statusCode}',
        'Something went wrong (${response.statusCode}). Please try again.');
  }

  /// Exchange the refresh token for new tokens. Concurrent callers share one call.
  Future<void> renew() => _refreshing ??= _renew().whenComplete(() => _refreshing = null);

  Future<void> _renew() async {
    final refresh = tokens.refreshToken;
    if (refresh == null) throw ApiException(401, 'unauthorized', 'Please sign in.');
    try {
      final data = await _send('POST', '/auth/refresh', body: {'refreshToken': refresh}, auth: false);
      await tokens.save(data['accessToken'] as String, data['refreshToken'] as String);
    } on ApiException catch (e) {
      if (e.status == 401) {
        await tokens.clear();
        onSignedOut?.call();
      }
      rethrow;
    }
  }

  static String newKey() {
    final random = Random.secure();
    return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }
}
